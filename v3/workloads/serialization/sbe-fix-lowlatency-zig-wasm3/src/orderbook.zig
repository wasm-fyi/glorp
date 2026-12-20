const schema = @import("schema.zig");
const wire = @import("sbe_wire.zig");

pub const NUM_INSTRUMENTS = 16;
pub const MAX_LEVELS = 10;

pub const PriceLevel = struct {
    price: i64 = 0,
    qty: i32 = 0,
    order_count: i32 = 0,
    active: bool = false,
};

pub const InstrumentBook = struct {
    security_id: i32 = 0,
    last_rpt_seq: u32 = 0,
    bids: [MAX_LEVELS]PriceLevel = @splat(.{}),
    asks: [MAX_LEVELS]PriceLevel = @splat(.{}),
    trade_volume: i64 = 0,
    vwap_num: i128 = 0,
    vwap_den: i128 = 0,
    next_exec_id: u64 = 1000,
    next_order_id: u64 = 50000,

    pub fn reset(self: *InstrumentBook, sec_id: i32) void {
        self.* = .{ .security_id = sec_id };
    }

    pub fn applyIncremental(self: *InstrumentBook, msg: *const schema.MDIncrementalRefreshBook) u64 {
        var applied: u64 = 0;
        const epoch_adj: i64 = @as(i64, msg.epoch_delta) * 100;
        var i: usize = 0;
        while (i < msg.entry_count) : (i += 1) {
            const e = &msg.entries[i];
            if (e.security_id != self.security_id) continue;
            if (e.rpt_seq > self.last_rpt_seq) {
                self.last_rpt_seq = e.rpt_seq;
            }
            if (e.md_entry_type == .trade) {
                if (e.md_entry_size > 0 and e.md_entry_px != wire.INT64_NULL) {
                    const px = e.md_entry_px + @as(i64, e.tick_bias) * 10_000 + epoch_adj;
                    self.trade_volume += e.md_entry_size;
                    self.vwap_num += @as(i128, px) * @as(i128, e.md_entry_size);
                    self.vwap_den += @as(i128, e.md_entry_size);
                }
                applied += 1;
                continue;
            }

            if (e.md_price_level == 0 or e.md_price_level > MAX_LEVELS) continue;
            const lvl_idx: usize = @as(usize, e.md_price_level - 1);
            const side_levels = if (e.md_entry_type == .bid) &self.bids else &self.asks;

            switch (e.md_update_action) {
                .new => {
                    // Shift deeper levels down
                    var k: usize = MAX_LEVELS - 1;
                    while (k > lvl_idx) : (k -= 1) {
                        side_levels[k] = side_levels[k - 1];
                    }
                    side_levels[lvl_idx] = .{
                        .price = e.md_entry_px,
                        .qty = e.md_entry_size,
                        .order_count = e.number_of_orders,
                        .active = true,
                    };
                },
                .change, .overlay => {
                    side_levels[lvl_idx] = .{
                        .price = e.md_entry_px,
                        .qty = e.md_entry_size,
                        .order_count = e.number_of_orders,
                        .active = e.md_entry_size > 0,
                    };
                },
                .delete => {
                    var k: usize = lvl_idx;
                    while (k + 1 < MAX_LEVELS) : (k += 1) {
                        side_levels[k] = side_levels[k + 1];
                    }
                    side_levels[MAX_LEVELS - 1] = .{};
                },
                .delete_thru => {
                    var k: usize = 0;
                    const keep_start = lvl_idx + 1;
                    while (k < MAX_LEVELS) : (k += 1) {
                        if (k + keep_start < MAX_LEVELS) {
                            side_levels[k] = side_levels[k + keep_start];
                        } else {
                            side_levels[k] = .{};
                        }
                    }
                },
                .delete_from => {
                    var k: usize = lvl_idx;
                    while (k < MAX_LEVELS) : (k += 1) {
                        side_levels[k] = .{};
                    }
                },
                _ => {},
            }

            // Incorporate nested order-ID level deltas into checksum/validation
            var j: usize = 0;
            while (j < e.order_count) : (j += 1) {
                const ord = &e.orders[j];
                const signed_delta: i64 = @as(i64, ord.delta_us);
                applied +%= @as(u64, @bitCast(@as(i64, ord.md_display_qty) + signed_delta)) ^ ord.order_id;
            }
            applied += 1;
        }
        return applied;
    }

    pub fn matchOrder(self: *InstrumentBook, ord: *const schema.NewOrderSingle) schema.ExecutionReport {
        self.next_order_id += 1;
        self.next_exec_id += 1;
        var rep = schema.ExecutionReport{
            .order_id = self.next_order_id,
            .cl_ord_id = ord.cl_ord_id,
            .exec_id = self.next_exec_id,
            .security_id = self.security_id,
            .leaves_qty = ord.order_qty,
            .cum_qty = 0,
            .ord_status = .new,
            .exec_type = '0',
            .avg_px_mantissa = 0,
        };

        if (ord.order_qty <= 0) {
            rep.ord_status = .rejected;
            rep.exec_type = '8';
            rep.leaves_qty = 0;
            return rep;
        }

        const opp_levels = if (ord.side == .buy) &self.asks else &self.bids;
        var total_px_qty: i128 = 0;

        var lvl: usize = 0;
        while (lvl < MAX_LEVELS and rep.leaves_qty > 0 and rep.fill_count < schema.MAX_FILLS) : (lvl += 1) {
            if (!opp_levels[lvl].active or opp_levels[lvl].qty <= 0) continue;
            const resting_px = opp_levels[lvl].price;
            const crosses = if (ord.ord_type == .market) true else if (ord.side == .buy) (resting_px <= ord.price_mantissa) else (resting_px >= ord.price_mantissa);
            if (!crosses) break;

            const fill_qty = @min(rep.leaves_qty, opp_levels[lvl].qty);
            opp_levels[lvl].qty -= fill_qty;
            if (opp_levels[lvl].qty == 0) opp_levels[lvl].active = false;

            const fidx: usize = rep.fill_count;
            rep.fills[fidx].fill_px_mantissa = resting_px;
            rep.fills[fidx].fill_qty = fill_qty;
            rep.fills[fidx].liquidity_flag = -1; // taker (tests signed i8)
            var t: usize = 0;
            while (t < 12) : (t += 1) {
                rep.fills[fidx].exec_tag[t] = @truncate(((self.next_exec_id >> @intCast((t % 8) * 4)) & 0xF) + 'A');
            }
            rep.fill_count += 1;
            rep.cum_qty += fill_qty;
            rep.leaves_qty -= fill_qty;
            total_px_qty += @as(i128, resting_px) * @as(i128, fill_qty);
            self.trade_volume += fill_qty;
            self.vwap_num += @as(i128, resting_px) * @as(i128, fill_qty);
            self.vwap_den += @as(i128, fill_qty);
        }

        if (rep.cum_qty > 0) {
            rep.avg_px_mantissa = @intCast(@divTrunc(total_px_qty, @as(i128, rep.cum_qty)));
            if (rep.leaves_qty == 0) {
                rep.ord_status = .filled;
                rep.exec_type = '2';
            } else if (ord.time_in_force == .ioc or ord.time_in_force == .fok) {
                rep.ord_status = .canceled;
                rep.exec_type = '4';
                rep.leaves_qty = 0;
            } else {
                rep.ord_status = .partially_filled;
                rep.exec_type = '1';
            }
        } else if (ord.time_in_force == .ioc or ord.time_in_force == .fok) {
            rep.ord_status = .canceled;
            rep.exec_type = '4';
            rep.leaves_qty = 0;
        }
        return rep;
    }

    pub fn digest(self: *const InstrumentBook) u64 {
        var h: u64 = 0xcbf29ce484222325 ^ @as(u64, @bitCast(@as(i64, self.security_id)));
        const FNV_PRIME: u64 = 0x100000001b3;
        h = (h ^ self.last_rpt_seq) *% FNV_PRIME;
        h = (h ^ @as(u64, @bitCast(self.trade_volume))) *% FNV_PRIME;
        for (self.bids) |b| {
            if (b.active) {
                h = (h ^ @as(u64, @bitCast(b.price))) *% FNV_PRIME;
                h = (h ^ @as(u64, @bitCast(@as(i64, b.qty)))) *% FNV_PRIME;
            }
        }
        for (self.asks) |a| {
            if (a.active) {
                h = (h ^ @as(u64, @bitCast(a.price))) *% FNV_PRIME;
                h = (h ^ @as(u64, @bitCast(@as(i64, a.qty)))) *% FNV_PRIME;
            }
        }
        if (self.vwap_den > 0) {
            const vwap: i64 = @intCast(@divTrunc(self.vwap_num, self.vwap_den));
            h = (h ^ @as(u64, @bitCast(vwap))) *% FNV_PRIME;
        }
        return h;
    }
};
