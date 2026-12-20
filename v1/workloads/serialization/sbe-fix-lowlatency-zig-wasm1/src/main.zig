const std = @import("std");
const wire = @import("sbe_wire.zig");
const schema = @import("schema.zig");
const ob = @import("orderbook.zig");

var g_wire_buf: [16384]u8 = undefined;
var g_exec_buf: [4096]u8 = undefined;
var g_books: [ob.NUM_INSTRUMENTS]ob.InstrumentBook = undefined;

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 1099511628211;
}

fn buildMdRefresh(rng: *u64, step: usize, sec_id: i32, base_px: f64) schema.MDIncrementalRefreshBook {
    var msg = schema.MDIncrementalRefreshBook{
        .transact_time = 1735000000_000_000_000 + @as(u64, step) * 125_000,
        .match_event_indicator = .{
            .last_quote_msg = (step & 1) == 0,
            .last_trade_msg = (step & 3) == 3,
            .last_volume_msg = (step & 3) == 3,
        },
        .epoch_delta = @intCast(@as(i32, @intCast(step % 17)) - 8),
        .channel_id = 310 + @as(u16, @intCast(sec_id & 7)),
        .entry_count = 6,
    };

    var idx: usize = 0;
    while (idx < 6) : (idx += 1) {
        const is_trade = (idx == 5) and ((step & 1) == 1);
        const is_bid = (idx < 3);
        const level: u8 = @intCast(if (is_bid) (idx + 1) else (idx - 2));
        const offset_ticks: f64 = if (is_bid)
            -@as(f64, @floatFromInt(level)) * 0.25
        else if (is_trade)
            0.0
        else
            @as(f64, @floatFromInt(level)) * 0.25;

        const qty_f: f64 = 10.0 + @as(f64, @floatFromInt((splitmix64(rng) & 127) + 1)) * 1.5;
        const action: schema.MDUpdateAction = if (step < 8)
            .new
        else switch ((splitmix64(rng) >> 3) & 3) {
            0 => .change,
            1 => .overlay,
            2 => .new,
            else => if (level > 3) .delete else .change,
        };

        var e = &msg.entries[idx];
        e.md_entry_px = schema.floatPriceToMantissa(base_px + offset_ticks, 10000);
        e.md_entry_size = schema.floatQtyToLots(qty_f);
        e.security_id = sec_id;
        e.rpt_seq = @intCast(step * 10 + idx + 1);
        e.number_of_orders = @intCast(((splitmix64(rng) >> 5) & 7) + 1);
        e.md_price_level = if (is_trade) 0 else level;
        e.md_update_action = action;
        e.md_entry_type = if (is_trade) .trade else if (is_bid) .bid else .offer;
        e.trade_date = 19720 + @as(u16, @intCast(step & 3));
        e.tick_bias = @intCast(@as(i32, @intCast((splitmix64(rng) >> 11) & 15)) - 8);

        e.order_count = 2;
        var j: usize = 0;
        while (j < 2) : (j += 1) {
            e.orders[j] = .{
                .order_id = 900000 + @as(u64, step * 16 + idx * 2 + j),
                .md_order_priority = 1000 + @as(u64, j * 50 + idx),
                .md_display_qty = @intCast(((splitmix64(rng) >> 7) & 63) + 5),
                .reference_id = @intCast(j + 1),
                .order_update_action = @intFromEnum(action),
                .delta_us = @intCast(@as(i32, @intCast((splitmix64(rng) >> 15) & 511)) - 256),
            };
        }
    }
    return msg;
}

export fn benchmark() u64 {
    var rng: u64 = 0x5BE_F18_C0DEC_0001;
    var hash: u64 = 14695981039346656037;

    for (&g_books, 0..) |*book, i| {
        book.reset(@intCast(1000 + i));
    }

    // Exercise 160 market-data & order-matching cycles across versions 1, 2, 3
    var step: usize = 0;
    while (step < 160) : (step += 1) {
        const inst_idx = step % ob.NUM_INSTRUMENTS;
        const sec_id: i32 = @intCast(1000 + inst_idx);
        const base_px: f64 = 4520.25 + @as(f64, @floatFromInt(inst_idx)) * 12.5 +
            @as(f64, @floatFromInt(@as(i32, @intCast(step % 9)) - 4)) * 0.25;

        const wire_ver: u16 = @intCast((step % 3) + 1);
        const md_msg = buildMdRefresh(&rng, step, sec_id, base_px);

        const written = md_msg.encode(&g_wire_buf, wire_ver) catch return 0xDEAD0001;
        hash = fnvMix(hash, written);

        // Full version decode
        const decoded = schema.MDIncrementalRefreshBook.decode(g_wire_buf[0..written], schema.SCHEMA_VERSION_LATEST) catch return 0xDEAD0002;
        if (decoded.entry_count != md_msg.entry_count) return 0xDEAD0003;
        if (decoded.entries[0].md_entry_px != md_msg.entries[0].md_entry_px) return 0xDEAD0004;

        // Cross-version guard test: decode a v3 wire frame using a v1-capped reader
        if (wire_ver == 3) {
            const v1_view = schema.MDIncrementalRefreshBook.decode(g_wire_buf[0..written], 1) catch return 0xDEAD0005;
            if (v1_view.entries[0].trade_date != wire.UINT16_NULL or v1_view.entries[0].tick_bias != 0) {
                return 0xDEAD0006;
            }
            hash = fnvMix(hash, @as(u64, @bitCast(v1_view.entries[0].md_entry_px)));
        }

        const applied = g_books[inst_idx].applyIncremental(&decoded);
        hash = fnvMix(hash, applied);

        // Every 2nd step: encode NewOrderSingle, decode it, match against book, encode/decode ExecutionReport
        if ((step & 1) == 0) {
            var nos = schema.NewOrderSingle{
                .cl_ord_id = 700000 + @as(u64, step),
                .security_id = sec_id,
                .order_qty = schema.floatQtyToLots(12.0 + @as(f64, @floatFromInt(step & 15))),
                .price_mantissa = schema.floatPriceToMantissa(base_px + @as(f64, if ((step & 2) == 0) 0.50 else -0.50), 10000),
                .side = if ((step & 2) == 0) .buy else .sell,
                .ord_type = if ((step & 7) == 6) .market else .limit,
                .time_in_force = if ((step & 4) == 0) .ioc else .day,
                .exec_inst = .{ .strict_limit = true },
                .expire_date = 19730,
                .party_count = 2,
            };
            @memcpy(nos.account[0..8], "GLORP_MM");
            @memcpy(nos.parties[0].party_id[0..6], "TRADER");
            nos.parties[0].party_role = 1;
            @memcpy(nos.parties[1].party_id[0..6], "FIRM01");
            nos.parties[1].party_role = 13;
            const note = "SBE-ALPHA-FLOW";
            @memcpy(nos.text_buf[0..note.len], note);
            nos.text_len = note.len;

            const nos_len = nos.encode(&g_wire_buf, if ((step & 4) == 0) 2 else 1) catch return 0xDEAD0007;
            const nos_dec = schema.NewOrderSingle.decode(g_wire_buf[0..nos_len]) catch return 0xDEAD0008;
            if (nos_dec.cl_ord_id != nos.cl_ord_id or nos_dec.price_mantissa != nos.price_mantissa) {
                return 0xDEAD0009;
            }

            const exec_rep = g_books[inst_idx].matchOrder(&nos_dec);
            const exec_len = exec_rep.encode(&g_exec_buf) catch return 0xDEAD000A;
            const exec_dec = schema.ExecutionReport.decode(g_exec_buf[0..exec_len]) catch return 0xDEAD000B;

            hash = fnvMix(hash, exec_len);
            hash = fnvMix(hash, @as(u64, @intCast(exec_dec.cum_qty)));
            hash = fnvMix(hash, @as(u64, @bitCast(exec_dec.avg_px_mantissa)));
            hash = fnvMix(hash, @intFromEnum(exec_dec.ord_status));
        }
    }

    for (&g_books) |*book| {
        hash = fnvMix(hash, book.digest());
    }
    return hash;
}
