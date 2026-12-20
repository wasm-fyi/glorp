const std = @import("std");
const wire = @import("sbe_wire.zig");

pub const SCHEMA_ID: u16 = 1;
pub const SCHEMA_VERSION_LATEST: u16 = 3;

pub const TEMPLATE_MD_INCREMENTAL: u16 = 46;
pub const TEMPLATE_NEW_ORDER_SINGLE: u16 = 514;
pub const TEMPLATE_EXECUTION_REPORT: u16 = 522;

pub const PRICE_SCALE: f64 = 100_000_000.0; // 1e8 (exponent -8)

/// Converts floating-point quote price to fixed-point DECIMAL64 mantissa using
/// saturating float-to-int semantics (emits wasm2 nontrapping-fptoint).
pub noinline fn floatPriceToMantissa(px: f64, tick_size: i64) i64 {
    const scaled = px * PRICE_SCALE;
    const raw: i64 = @intFromFloat(scaled);
    if (tick_size <= 1) return raw;
    const rem = @rem(raw, tick_size);
    return raw - rem;
}

/// Converts floating-point order quantity to clamped integer using saturating float-to-int.
pub noinline fn floatQtyToLots(qty: f64) i32 {
    const clamped = if (qty < 0.0) 0.0 else if (qty > 1_000_000.0) 1_000_000.0 else qty;
    return @intFromFloat(clamped);
}

pub const MatchEventIndicator = packed struct(u8) {
    last_trade_msg: bool = false,
    last_volume_msg: bool = false,
    last_quote_msg: bool = false,
    last_stats_msg: bool = false,
    last_imbalance_msg: bool = false,
    last_ctp: bool = false,
    recovery_msg: bool = false,
    reserved: bool = false,
};

pub const ExecInst = packed struct(u8) {
    all_or_none: bool = false,
    participate_dont_initiate: bool = false,
    strict_limit: bool = false,
    cancel_on_disconnect: bool = false,
    _pad: u4 = 0,
};

pub const MDUpdateAction = enum(u8) {
    new = 0,
    change = 1,
    delete = 2,
    delete_thru = 3,
    delete_from = 4,
    overlay = 5,
    _,
};

pub const MDEntryType = enum(u8) {
    bid = '0',
    offer = '1',
    trade = '2',
    imbalance = 'A',
    _,
};

pub const Side = enum(u8) {
    buy = 1,
    sell = 2,
    _,
};

pub const OrdType = enum(u8) {
    market = 1,
    limit = 2,
    stop_limit = 4,
    _,
};

pub const TimeInForce = enum(u8) {
    day = 0,
    gtc = 1,
    ioc = 3,
    fok = 4,
    _,
};

pub const OrdStatus = enum(u8) {
    new = '0',
    partially_filled = '1',
    filled = '2',
    canceled = '4',
    rejected = '8',
    _,
};

pub const MAX_MD_ENTRIES = 16;
pub const MAX_ORDER_ID_ENTRIES = 8;
pub const MAX_PARTIES = 4;
pub const MAX_FILLS = 8;
pub const MAX_CONTRA = 4;

pub const OrderIdEntry = struct {
    order_id: u64 = 0,
    md_order_priority: u64 = 0,
    md_display_qty: i32 = 0,
    reference_id: u8 = 0,
    order_update_action: u8 = 0,
    // v3 field: signed microsecond delta (tests sign-extension from i16 -> i64)
    delta_us: i16 = 0,
};

pub const MDEntry = struct {
    md_entry_px: i64 = 0,
    md_entry_size: i32 = 0,
    security_id: i32 = 0,
    rpt_seq: u32 = 0,
    number_of_orders: i32 = 0,
    md_price_level: u8 = 0,
    md_update_action: MDUpdateAction = .new,
    md_entry_type: MDEntryType = .bid,
    // v2 field
    trade_date: u16 = wire.UINT16_NULL,
    // v3 field (signed offset in ticks)
    tick_bias: i8 = 0,
    order_count: u16 = 0,
    orders: [MAX_ORDER_ID_ENTRIES]OrderIdEntry = @splat(.{}),
};

pub const MDIncrementalRefreshBook = struct {
    transact_time: u64 = 0,
    match_event_indicator: MatchEventIndicator = .{},
    // v2 field: signed sequence epoch delta
    epoch_delta: i16 = 0,
    // v3 field: venue channel id
    channel_id: u16 = 310,
    entry_count: u16 = 0,
    entries: [MAX_MD_ENTRIES]MDEntry = @splat(.{}),

    pub fn rootBlockLength(version: u16) u16 {
        return switch (version) {
            1 => 11,
            2 => 13,
            else => 15,
        };
    }

    pub fn entryBlockLength(version: u16) u16 {
        return switch (version) {
            1 => 27,
            2 => 29,
            else => 30,
        };
    }

    pub fn orderBlockLength(version: u16) u16 {
        return if (version >= 3) 24 else 22;
    }

    pub fn encode(self: *const MDIncrementalRefreshBook, buf: []u8, version: u16) wire.SbeError!usize {
        const root_len = rootBlockLength(version);
        const hdr = wire.MessageHeader{
            .block_length = root_len,
            .template_id = TEMPLATE_MD_INCREMENTAL,
            .schema_id = SCHEMA_ID,
            .version = version,
        };
        const after_hdr = try hdr.encode(buf, 0);
        var w = wire.WriterCursor.init(buf, after_hdr);

        const root_base = try w.reserveBlock(root_len);
        w.putU64(root_base, 0, self.transact_time);
        w.putU8(root_base, 8, @bitCast(self.match_event_indicator));
        if (version >= 2) w.putI16(root_base, 11, self.epoch_delta);
        if (version >= 3) w.putU16(root_base, 13, self.channel_id);

        const e_len = entryBlockLength(version);
        try w.writeGroupHeader(e_len, self.entry_count);

        var i: usize = 0;
        while (i < self.entry_count) : (i += 1) {
            const e = &self.entries[i];
            const eb = try w.reserveBlock(e_len);
            w.putI64(eb, 0, e.md_entry_px);
            w.putI32(eb, 8, e.md_entry_size);
            w.putI32(eb, 12, e.security_id);
            w.putU32(eb, 16, e.rpt_seq);
            w.putI32(eb, 20, e.number_of_orders);
            w.putU8(eb, 24, e.md_price_level);
            w.putU8(eb, 25, @intFromEnum(e.md_update_action));
            w.putU8(eb, 26, @intFromEnum(e.md_entry_type));
            if (version >= 2) w.putU16(eb, 27, e.trade_date);
            if (version >= 3) w.putI8(eb, 29, e.tick_bias);

            const o_len = orderBlockLength(version);
            try w.writeGroupHeader(o_len, e.order_count);
            var j: usize = 0;
            while (j < e.order_count) : (j += 1) {
                const o = &e.orders[j];
                const ob = try w.reserveBlock(o_len);
                w.putU64(ob, 0, o.order_id);
                w.putU64(ob, 8, o.md_order_priority);
                w.putI32(ob, 16, o.md_display_qty);
                w.putU8(ob, 20, o.reference_id);
                w.putU8(ob, 21, o.order_update_action);
                if (version >= 3) w.putI16(ob, 22, o.delta_us);
            }
        }
        return w.pos;
    }

    pub fn decode(buf: []const u8, max_reader_version: u16) wire.SbeError!MDIncrementalRefreshBook {
        const hdr = try wire.MessageHeader.decode(buf, 0);
        if (hdr.schema_id != SCHEMA_ID or hdr.template_id != TEMPLATE_MD_INCREMENTAL) {
            return wire.SbeError.SchemaMismatch;
        }
        const effective_ver = @min(hdr.version, max_reader_version);
        var r = wire.ReaderCursor.init(buf, wire.MessageHeader.WIRE_SIZE, effective_ver);
        const root_base = try r.enterBlock(hdr.block_length, 11);

        var out = MDIncrementalRefreshBook{};
        out.transact_time = r.fieldU64(root_base, hdr.block_length, 0, 1, 0);
        out.match_event_indicator = @bitCast(r.fieldU8(root_base, hdr.block_length, 8, 1, 0));
        out.epoch_delta = r.fieldI16(root_base, hdr.block_length, 11, 2, 0);
        out.channel_id = r.fieldU16(root_base, hdr.block_length, 13, 3, 310);

        const g_entries = try r.readGroupHeader();
        if (g_entries.num_in_group > MAX_MD_ENTRIES) return wire.SbeError.InvalidGroupCount;
        out.entry_count = g_entries.num_in_group;

        var i: usize = 0;
        while (i < g_entries.num_in_group) : (i += 1) {
            const eb = try r.enterBlock(g_entries.block_length, 27);
            var e = &out.entries[i];
            e.md_entry_px = r.fieldI64(eb, g_entries.block_length, 0, 1, wire.INT64_NULL);
            e.md_entry_size = r.fieldI32(eb, g_entries.block_length, 8, 1, wire.INT32_NULL);
            e.security_id = r.fieldI32(eb, g_entries.block_length, 12, 1, 0);
            e.rpt_seq = r.fieldU32(eb, g_entries.block_length, 16, 1, 0);
            e.number_of_orders = r.fieldI32(eb, g_entries.block_length, 20, 1, 0);
            e.md_price_level = r.fieldU8(eb, g_entries.block_length, 24, 1, 0);
            e.md_update_action = @enumFromInt(r.fieldU8(eb, g_entries.block_length, 25, 1, 0));
            e.md_entry_type = @enumFromInt(r.fieldU8(eb, g_entries.block_length, 26, 1, '0'));
            e.trade_date = r.fieldU16(eb, g_entries.block_length, 27, 2, wire.UINT16_NULL);
            e.tick_bias = r.fieldI8(eb, g_entries.block_length, 29, 3, 0);

            const g_orders = try r.readGroupHeader();
            if (g_orders.num_in_group > MAX_ORDER_ID_ENTRIES) return wire.SbeError.InvalidGroupCount;
            e.order_count = g_orders.num_in_group;
            var j: usize = 0;
            while (j < g_orders.num_in_group) : (j += 1) {
                const ob = try r.enterBlock(g_orders.block_length, 22);
                var o = &e.orders[j];
                o.order_id = r.fieldU64(ob, g_orders.block_length, 0, 1, 0);
                o.md_order_priority = r.fieldU64(ob, g_orders.block_length, 8, 1, 0);
                o.md_display_qty = r.fieldI32(ob, g_orders.block_length, 16, 1, 0);
                o.reference_id = r.fieldU8(ob, g_orders.block_length, 20, 1, 0);
                o.order_update_action = r.fieldU8(ob, g_orders.block_length, 21, 1, 0);
                o.delta_us = r.fieldI16(ob, g_orders.block_length, 22, 3, 0);
            }
        }
        return out;
    }
};

pub const PartyEntry = struct {
    party_id: [8]u8 = @splat(0),
    party_role: u8 = 0,
    party_source: u8 = 'D',
};

pub const NewOrderSingle = struct {
    cl_ord_id: u64 = 0,
    account: [16]u8 = @splat(0),
    security_id: i32 = 0,
    order_qty: i32 = 0,
    price_mantissa: i64 = 0,
    stop_px_mantissa: i64 = wire.INT64_NULL,
    side: Side = .buy,
    ord_type: OrdType = .limit,
    time_in_force: TimeInForce = .day,
    exec_inst: ExecInst = .{},
    expire_date: u16 = wire.UINT16_NULL,
    party_count: u16 = 0,
    parties: [MAX_PARTIES]PartyEntry = @splat(.{}),
    text_len: usize = 0,
    text_buf: [64]u8 = @splat(0),

    pub fn encode(self: *const NewOrderSingle, buf: []u8, version: u16) wire.SbeError!usize {
        const root_len: u16 = if (version >= 2) 54 else 52;
        const hdr = wire.MessageHeader{
            .block_length = root_len,
            .template_id = TEMPLATE_NEW_ORDER_SINGLE,
            .schema_id = SCHEMA_ID,
            .version = version,
        };
        const after_hdr = try hdr.encode(buf, 0);
        var w = wire.WriterCursor.init(buf, after_hdr);
        const base = try w.reserveBlock(root_len);

        w.putU64(base, 0, self.cl_ord_id);
        w.putBytes(base, 8, &self.account);
        w.putI32(base, 24, self.security_id);
        w.putI32(base, 28, self.order_qty);
        w.putI64(base, 32, self.price_mantissa);
        w.putI64(base, 40, self.stop_px_mantissa);
        w.putU8(base, 48, @intFromEnum(self.side));
        w.putU8(base, 49, @intFromEnum(self.ord_type));
        w.putU8(base, 50, @intFromEnum(self.time_in_force));
        w.putU8(base, 51, @bitCast(self.exec_inst));
        if (version >= 2) w.putU16(base, 52, self.expire_date);

        try w.writeGroupHeader(10, self.party_count);
        var i: usize = 0;
        while (i < self.party_count) : (i += 1) {
            const pb = try w.reserveBlock(10);
            w.putBytes(pb, 0, &self.parties[i].party_id);
            w.putU8(pb, 8, self.parties[i].party_role);
            w.putU8(pb, 9, self.parties[i].party_source);
        }
        try w.writeVarData(self.text_buf[0..self.text_len]);
        return w.pos;
    }

    pub fn decode(buf: []const u8) wire.SbeError!NewOrderSingle {
        const hdr = try wire.MessageHeader.decode(buf, 0);
        if (hdr.schema_id != SCHEMA_ID or hdr.template_id != TEMPLATE_NEW_ORDER_SINGLE) {
            return wire.SbeError.SchemaMismatch;
        }
        var r = wire.ReaderCursor.init(buf, wire.MessageHeader.WIRE_SIZE, hdr.version);
        const base = try r.enterBlock(hdr.block_length, 52);

        var out = NewOrderSingle{};
        out.cl_ord_id = r.fieldU64(base, hdr.block_length, 0, 1, 0);
        out.account = r.fieldBytes(base, hdr.block_length, 8, 16, 1);
        out.security_id = r.fieldI32(base, hdr.block_length, 24, 1, 0);
        out.order_qty = r.fieldI32(base, hdr.block_length, 28, 1, 0);
        out.price_mantissa = r.fieldI64(base, hdr.block_length, 32, 1, wire.INT64_NULL);
        out.stop_px_mantissa = r.fieldI64(base, hdr.block_length, 40, 1, wire.INT64_NULL);
        out.side = @enumFromInt(r.fieldU8(base, hdr.block_length, 48, 1, 1));
        out.ord_type = @enumFromInt(r.fieldU8(base, hdr.block_length, 49, 1, 2));
        out.time_in_force = @enumFromInt(r.fieldU8(base, hdr.block_length, 50, 1, 0));
        out.exec_inst = @bitCast(r.fieldU8(base, hdr.block_length, 51, 1, 0));
        out.expire_date = r.fieldU16(base, hdr.block_length, 52, 2, wire.UINT16_NULL);

        const gp = try r.readGroupHeader();
        if (gp.num_in_group > MAX_PARTIES) return wire.SbeError.InvalidGroupCount;
        out.party_count = gp.num_in_group;
        var i: usize = 0;
        while (i < gp.num_in_group) : (i += 1) {
            const pb = try r.enterBlock(gp.block_length, 10);
            out.parties[i].party_id = r.fieldBytes(pb, gp.block_length, 0, 8, 1);
            out.parties[i].party_role = r.fieldU8(pb, gp.block_length, 8, 1, 0);
            out.parties[i].party_source = r.fieldU8(pb, gp.block_length, 9, 1, 'D');
        }
        const txt = try r.readVarData();
        const copy_len = @min(txt.len, out.text_buf.len);
        if (copy_len > 0) @memcpy(out.text_buf[0..copy_len], txt[0..copy_len]);
        out.text_len = copy_len;
        return out;
    }
};

pub const FillEntry = struct {
    fill_px_mantissa: i64 = 0,
    fill_qty: i32 = 0,
    liquidity_flag: i8 = 0,
    exec_tag: [12]u8 = @splat(0),
};

pub const ExecutionReport = struct {
    order_id: u64 = 0,
    cl_ord_id: u64 = 0,
    exec_id: u64 = 0,
    security_id: i32 = 0,
    leaves_qty: i32 = 0,
    cum_qty: i32 = 0,
    ord_status: OrdStatus = .new,
    exec_type: u8 = '0',
    avg_px_mantissa: i64 = 0,
    fill_count: u16 = 0,
    fills: [MAX_FILLS]FillEntry = @splat(.{}),

    pub fn encode(self: *const ExecutionReport, buf: []u8) wire.SbeError!usize {
        const root_len: u16 = 46;
        const hdr = wire.MessageHeader{
            .block_length = root_len,
            .template_id = TEMPLATE_EXECUTION_REPORT,
            .schema_id = SCHEMA_ID,
            .version = SCHEMA_VERSION_LATEST,
        };
        const after_hdr = try hdr.encode(buf, 0);
        var w = wire.WriterCursor.init(buf, after_hdr);
        const base = try w.reserveBlock(root_len);

        w.putU64(base, 0, self.order_id);
        w.putU64(base, 8, self.cl_ord_id);
        w.putU64(base, 16, self.exec_id);
        w.putI32(base, 24, self.security_id);
        w.putI32(base, 28, self.leaves_qty);
        w.putI32(base, 32, self.cum_qty);
        w.putU8(base, 36, @intFromEnum(self.ord_status));
        w.putU8(base, 37, self.exec_type);
        w.putI64(base, 38, self.avg_px_mantissa);

        try w.writeGroupHeader(13, self.fill_count);
        var i: usize = 0;
        while (i < self.fill_count) : (i += 1) {
            const fb = try w.reserveBlock(13);
            w.putI64(fb, 0, self.fills[i].fill_px_mantissa);
            w.putI32(fb, 8, self.fills[i].fill_qty);
            w.putI8(fb, 12, self.fills[i].liquidity_flag);
            try w.writeVarData(&self.fills[i].exec_tag);
        }
        return w.pos;
    }

    pub fn decode(buf: []const u8) wire.SbeError!ExecutionReport {
        const hdr = try wire.MessageHeader.decode(buf, 0);
        if (hdr.schema_id != SCHEMA_ID or hdr.template_id != TEMPLATE_EXECUTION_REPORT) {
            return wire.SbeError.SchemaMismatch;
        }
        var r = wire.ReaderCursor.init(buf, wire.MessageHeader.WIRE_SIZE, hdr.version);
        const base = try r.enterBlock(hdr.block_length, 46);

        var out = ExecutionReport{};
        out.order_id = r.fieldU64(base, hdr.block_length, 0, 1, 0);
        out.cl_ord_id = r.fieldU64(base, hdr.block_length, 8, 1, 0);
        out.exec_id = r.fieldU64(base, hdr.block_length, 16, 1, 0);
        out.security_id = r.fieldI32(base, hdr.block_length, 24, 1, 0);
        out.leaves_qty = r.fieldI32(base, hdr.block_length, 28, 1, 0);
        out.cum_qty = r.fieldI32(base, hdr.block_length, 32, 1, 0);
        out.ord_status = @enumFromInt(r.fieldU8(base, hdr.block_length, 36, 1, '0'));
        out.exec_type = r.fieldU8(base, hdr.block_length, 37, 1, '0');
        out.avg_px_mantissa = r.fieldI64(base, hdr.block_length, 38, 1, 0);

        const gf = try r.readGroupHeader();
        if (gf.num_in_group > MAX_FILLS) return wire.SbeError.InvalidGroupCount;
        out.fill_count = gf.num_in_group;
        var i: usize = 0;
        while (i < gf.num_in_group) : (i += 1) {
            const fb = try r.enterBlock(gf.block_length, 13);
            out.fills[i].fill_px_mantissa = r.fieldI64(fb, gf.block_length, 0, 1, 0);
            out.fills[i].fill_qty = r.fieldI32(fb, gf.block_length, 8, 1, 0);
            out.fills[i].liquidity_flag = r.fieldI8(fb, gf.block_length, 12, 1, 0);
            const tag = try r.readVarData();
            const n = @min(tag.len, out.fills[i].exec_tag.len);
            if (n > 0) @memcpy(out.fills[i].exec_tag[0..n], tag[0..n]);
        }
        return out;
    }
};
