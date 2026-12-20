const std = @import("std");
const wire = @import("wire.zig");
const schema_mod = @import("schema.zig");
const datum_mod = @import("datum.zig");

const SchemaId = schema_mod.SchemaId;
const SchemaRegistry = schema_mod.SchemaRegistry;
const Datum = datum_mod.Datum;

pub const CodecError = wire.WireError || error{
    TypeMismatch,
    InvalidEnumIndex,
    InvalidUnionBranch,
    FixedLengthMismatch,
    IncompatibleSchema,
    MissingRequiredField,
    OutOfMemory,
};

pub fn encodeDatum(
    w: *wire.Writer,
    reg: *const SchemaRegistry,
    sid: SchemaId,
    d: Datum,
    use_block_sizes: bool,
) CodecError!void {
    const node = reg.get(sid).*;
    switch (node) {
        .null_t => if (d != .null_val) return error.TypeMismatch,
        .boolean_t => {
            if (d != .boolean) return error.TypeMismatch;
            try w.writeBool(d.boolean);
        },
        .int_t => {
            if (d != .int) return error.TypeMismatch;
            try w.writeInt(d.int);
        },
        .long_t => {
            if (d != .long) return error.TypeMismatch;
            try w.writeLong(d.long);
        },
        .float_t => {
            if (d != .float) return error.TypeMismatch;
            try w.writeFloat(d.float);
        },
        .double_t => {
            if (d != .double) return error.TypeMismatch;
            try w.writeDouble(d.double);
        },
        .bytes_t => {
            if (d != .bytes) return error.TypeMismatch;
            try w.writeBytes(d.bytes);
        },
        .string_t => {
            if (d != .string) return error.TypeMismatch;
            try w.writeBytes(d.string);
        },
        .fixed_t => |fx| {
            if (d != .fixed or d.fixed.len != fx.size) return error.FixedLengthMismatch;
            try w.writeAll(d.fixed);
        },
        .enum_t => |ed| {
            if (d != .enum_sym) return error.TypeMismatch;
            if (d.enum_sym.index >= ed.symbols.len) return error.InvalidEnumIndex;
            try w.writeInt(@intCast(d.enum_sym.index));
        },
        .array_t => |el_id| {
            if (d != .array) return error.TypeMismatch;
            const arr = d.array;
            if (arr.len > 0) {
                if (use_block_sizes) {
                    const hdr_reserve: usize = 20;
                    if (w.pos + hdr_reserve > w.buf.len) return error.BufferTooSmall;
                    const body_start = w.pos + hdr_reserve;
                    const saved_pos = w.pos;
                    w.pos = body_start;
                    for (arr) |item| {
                        try encodeDatum(w, reg, el_id, item, use_block_sizes);
                    }
                    const body_len = w.pos - body_start;
                    var hdr_buf: [20]u8 = undefined;
                    var hw = wire.Writer.init(&hdr_buf);
                    try hw.writeLong(-@as(i64, @intCast(arr.len)));
                    try hw.writeLong(@intCast(body_len));
                    const hlen = hw.pos;
                    @memcpy(w.buf[saved_pos .. saved_pos + hlen], hdr_buf[0..hlen]);
                    std.mem.copyForwards(u8, w.buf[saved_pos + hlen .. saved_pos + hlen + body_len], w.buf[body_start .. body_start + body_len]);
                    w.pos = saved_pos + hlen + body_len;
                } else {
                    try w.writeLong(@intCast(arr.len));
                    for (arr) |item| {
                        try encodeDatum(w, reg, el_id, item, false);
                    }
                }
            }
            try w.writeLong(0);
        },
        .map_t => |val_id| {
            if (d != .map) return error.TypeMismatch;
            const m = d.map;
            if (m.len > 0) {
                if (use_block_sizes) {
                    const hdr_reserve: usize = 20;
                    if (w.pos + hdr_reserve > w.buf.len) return error.BufferTooSmall;
                    const body_start = w.pos + hdr_reserve;
                    const saved_pos = w.pos;
                    w.pos = body_start;
                    for (m) |kv| {
                        try w.writeBytes(kv.key);
                        try encodeDatum(w, reg, val_id, kv.val, use_block_sizes);
                    }
                    const body_len = w.pos - body_start;
                    var hdr_buf: [20]u8 = undefined;
                    var hw = wire.Writer.init(&hdr_buf);
                    try hw.writeLong(-@as(i64, @intCast(m.len)));
                    try hw.writeLong(@intCast(body_len));
                    const hlen = hw.pos;
                    @memcpy(w.buf[saved_pos .. saved_pos + hlen], hdr_buf[0..hlen]);
                    std.mem.copyForwards(u8, w.buf[saved_pos + hlen .. saved_pos + hlen + body_len], w.buf[body_start .. body_start + body_len]);
                    w.pos = saved_pos + hlen + body_len;
                } else {
                    try w.writeLong(@intCast(m.len));
                    for (m) |kv| {
                        try w.writeBytes(kv.key);
                        try encodeDatum(w, reg, val_id, kv.val, false);
                    }
                }
            }
            try w.writeLong(0);
        },
        .union_t => |branches| {
            if (d != .union_val) return error.TypeMismatch;
            if (d.union_val.branch >= branches.len) return error.InvalidUnionBranch;
            try w.writeLong(@intCast(d.union_val.branch));
            try encodeDatum(w, reg, branches[d.union_val.branch], d.union_val.payload.*, use_block_sizes);
        },
        .record_t => |rec| {
            if (d != .record or d.record.len != rec.fields.len) return error.TypeMismatch;
            for (rec.fields, d.record) |f, fv| {
                try encodeDatum(w, reg, f.schema, fv, use_block_sizes);
            }
        },
    }
}

pub fn decodeDatum(
    alloc: std.mem.Allocator,
    r: *wire.Reader,
    reg: *const SchemaRegistry,
    sid: SchemaId,
) CodecError!Datum {
    const node = reg.get(sid).*;
    return switch (node) {
        .null_t => Datum{ .null_val = {} },
        .boolean_t => Datum{ .boolean = try r.readBool() },
        .int_t => Datum{ .int = try r.readInt() },
        .long_t => Datum{ .long = try r.readLong() },
        .float_t => Datum{ .float = try r.readFloat() },
        .double_t => Datum{ .double = try r.readDouble() },
        .bytes_t => blk: {
            const raw = try r.readBytes();
            const copy = alloc.alloc(u8, raw.len) catch return error.OutOfMemory;
            @memcpy(copy, raw);
            break :blk Datum{ .bytes = copy };
        },
        .string_t => blk: {
            const raw = try r.readBytes();
            const copy = alloc.alloc(u8, raw.len) catch return error.OutOfMemory;
            @memcpy(copy, raw);
            break :blk Datum{ .string = copy };
        },
        .fixed_t => |fx| blk: {
            const raw = try r.readSlice(fx.size);
            const copy = alloc.alloc(u8, fx.size) catch return error.OutOfMemory;
            @memcpy(copy, raw);
            break :blk Datum{ .fixed = copy };
        },
        .enum_t => |ed| blk: {
            const idx_i = try r.readInt();
            if (idx_i < 0 or @as(usize, @intCast(idx_i)) >= ed.symbols.len) return error.InvalidEnumIndex;
            const idx: u32 = @intCast(idx_i);
            break :blk Datum{ .enum_sym = .{ .index = idx, .symbol = ed.symbols[idx] } };
        },
        .array_t => |el_id| blk: {
            var total: usize = 0;
            var chunks: [32][]Datum = undefined;
            var chunk_cnt: usize = 0;
            while (true) {
                const hdr = try r.readBlockHeader();
                if (hdr.count == 0) break;
                if (chunk_cnt >= chunks.len) return error.Overflow;
                const sl = alloc.alloc(Datum, hdr.count) catch return error.OutOfMemory;
                for (0..hdr.count) |i| {
                    sl[i] = try decodeDatum(alloc, r, reg, el_id);
                }
                chunks[chunk_cnt] = sl;
                chunk_cnt += 1;
                total += hdr.count;
            }
            const flat = alloc.alloc(Datum, total) catch return error.OutOfMemory;
            var off: usize = 0;
            for (chunks[0..chunk_cnt]) |ch| {
                @memcpy(flat[off .. off + ch.len], ch);
                off += ch.len;
            }
            break :blk Datum{ .array = flat };
        },
        .map_t => |val_id| blk: {
            var total: usize = 0;
            var chunks: [32][]datum_mod.MapEntry = undefined;
            var chunk_cnt: usize = 0;
            while (true) {
                const hdr = try r.readBlockHeader();
                if (hdr.count == 0) break;
                if (chunk_cnt >= chunks.len) return error.Overflow;
                const sl = alloc.alloc(datum_mod.MapEntry, hdr.count) catch return error.OutOfMemory;
                for (0..hdr.count) |i| {
                    const rk = try r.readBytes();
                    const kcopy = alloc.alloc(u8, rk.len) catch return error.OutOfMemory;
                    @memcpy(kcopy, rk);
                    sl[i] = .{
                        .key = kcopy,
                        .val = try decodeDatum(alloc, r, reg, val_id),
                    };
                }
                chunks[chunk_cnt] = sl;
                chunk_cnt += 1;
                total += hdr.count;
            }
            const flat = alloc.alloc(datum_mod.MapEntry, total) catch return error.OutOfMemory;
            var off: usize = 0;
            for (chunks[0..chunk_cnt]) |ch| {
                @memcpy(flat[off .. off + ch.len], ch);
                off += ch.len;
            }
            break :blk Datum{ .map = flat };
        },
        .union_t => |branches| blk: {
            const br_i = try r.readLong();
            if (br_i < 0 or @as(usize, @intCast(br_i)) >= branches.len) return error.InvalidUnionBranch;
            const br: u32 = @intCast(br_i);
            const payload = alloc.create(Datum) catch return error.OutOfMemory;
            payload.* = try decodeDatum(alloc, r, reg, branches[br]);
            break :blk Datum{ .union_val = .{ .branch = br, .payload = payload } };
        },
        .record_t => |rec| blk: {
            const fields = alloc.alloc(Datum, rec.fields.len) catch return error.OutOfMemory;
            for (rec.fields, 0..) |f, i| {
                fields[i] = try decodeDatum(alloc, r, reg, f.schema);
            }
            break :blk Datum{ .record = fields };
        },
    };
}

pub fn skipDatum(r: *wire.Reader, reg: *const SchemaRegistry, sid: SchemaId) CodecError!void {
    const node = reg.get(sid).*;
    switch (node) {
        .null_t => {},
        .boolean_t => _ = try r.readBool(),
        .int_t => _ = try r.readInt(),
        .long_t => _ = try r.readLong(),
        .float_t => try r.skip(4),
        .double_t => try r.skip(8),
        .bytes_t, .string_t => _ = try r.readBytes(),
        .fixed_t => |fx| try r.skip(fx.size),
        .enum_t => _ = try r.readInt(),
        .array_t => |el_id| {
            while (true) {
                const hdr = try r.readBlockHeader();
                if (hdr.count == 0) break;
                if (hdr.byte_size) |bsz| {
                    try r.skip(bsz);
                } else {
                    for (0..hdr.count) |_| try skipDatum(r, reg, el_id);
                }
            }
        },
        .map_t => |val_id| {
            while (true) {
                const hdr = try r.readBlockHeader();
                if (hdr.count == 0) break;
                if (hdr.byte_size) |bsz| {
                    try r.skip(bsz);
                } else {
                    for (0..hdr.count) |_| {
                        _ = try r.readBytes();
                        try skipDatum(r, reg, val_id);
                    }
                }
            }
        },
        .union_t => |branches| {
            const br_i = try r.readLong();
            if (br_i < 0 or @as(usize, @intCast(br_i)) >= branches.len) return error.InvalidUnionBranch;
            try skipDatum(r, reg, branches[@intCast(br_i)]);
        },
        .record_t => |rec| {
            for (rec.fields) |f| try skipDatum(r, reg, f.schema);
        },
    }
}

fn schemasCompatible(
    w_reg: *const SchemaRegistry,
    w_id: SchemaId,
    r_reg: *const SchemaRegistry,
    r_id: SchemaId,
) bool {
    const wn = w_reg.get(w_id).*;
    const rn = r_reg.get(r_id).*;
    if (wn == .union_t) return false;
    if (rn == .union_t) {
        for (rn.union_t) |br| {
            if (schemasCompatible(w_reg, w_id, r_reg, br)) return true;
        }
        return false;
    }
    return switch (wn) {
        .null_t => rn == .null_t,
        .boolean_t => rn == .boolean_t,
        .int_t => rn == .int_t or rn == .long_t or rn == .float_t or rn == .double_t,
        .long_t => rn == .long_t or rn == .float_t or rn == .double_t,
        .float_t => rn == .float_t or rn == .double_t,
        .double_t => rn == .double_t,
        .bytes_t => rn == .bytes_t or rn == .string_t,
        .string_t => rn == .string_t or rn == .bytes_t,
        .fixed_t => |wf| rn == .fixed_t and rn.fixed_t.size == wf.size and std.mem.eql(u8, rn.fixed_t.name, wf.name),
        .enum_t => |we| rn == .enum_t and std.mem.eql(u8, rn.enum_t.name, we.name),
        .array_t => rn == .array_t,
        .map_t => rn == .map_t,
        .record_t => |wr| rn == .record_t and std.mem.eql(u8, rn.record_t.name, wr.name),
        .union_t => unreachable,
    };
}

/// Decodes Avro wire bytes produced by `writer_schema` into a Datum conforming to `reader_schema`.
pub fn resolveDatum(
    alloc: std.mem.Allocator,
    r: *wire.Reader,
    w_reg: *const SchemaRegistry,
    w_id: SchemaId,
    r_reg: *const SchemaRegistry,
    r_id: SchemaId,
) CodecError!Datum {
    const wn = w_reg.get(w_id).*;
    const rn = r_reg.get(r_id).*;

    // If writer is a union, read writer branch and resolve that concrete branch against reader
    if (wn == .union_t) {
        const br_i = try r.readLong();
        if (br_i < 0 or @as(usize, @intCast(br_i)) >= wn.union_t.len) return error.InvalidUnionBranch;
        return resolveDatum(alloc, r, w_reg, wn.union_t[@intCast(br_i)], r_reg, r_id);
    }

    // If reader is a union (and writer is not), pick first compatible branch in reader union
    if (rn == .union_t) {
        for (rn.union_t, 0..) |br_id, bi| {
            if (schemasCompatible(w_reg, w_id, r_reg, br_id)) {
                const payload = alloc.create(Datum) catch return error.OutOfMemory;
                payload.* = try resolveDatum(alloc, r, w_reg, w_id, r_reg, br_id);
                return Datum{ .union_val = .{ .branch = @intCast(bi), .payload = payload } };
            }
        }
        return error.IncompatibleSchema;
    }

    switch (wn) {
        .null_t => return if (rn == .null_t) Datum{ .null_val = {} } else error.IncompatibleSchema,
        .boolean_t => return if (rn == .boolean_t) Datum{ .boolean = try r.readBool() } else error.IncompatibleSchema,
        .int_t => {
            const v = try r.readInt();
            return switch (rn) {
                .int_t => Datum{ .int = v },
                .long_t => Datum{ .long = @intCast(v) },
                .float_t => Datum{ .float = @floatFromInt(v) },
                .double_t => Datum{ .double = @floatFromInt(v) },
                else => error.IncompatibleSchema,
            };
        },
        .long_t => {
            const v = try r.readLong();
            return switch (rn) {
                .long_t => Datum{ .long = v },
                .float_t => Datum{ .float = @floatFromInt(v) },
                .double_t => Datum{ .double = @floatFromInt(v) },
                else => error.IncompatibleSchema,
            };
        },
        .float_t => {
            const v = try r.readFloat();
            return switch (rn) {
                .float_t => Datum{ .float = v },
                .double_t => Datum{ .double = @floatCast(v) },
                else => error.IncompatibleSchema,
            };
        },
        .double_t => return if (rn == .double_t) Datum{ .double = try r.readDouble() } else error.IncompatibleSchema,
        .bytes_t, .string_t => {
            const raw = try r.readBytes();
            const copy = alloc.alloc(u8, raw.len) catch return error.OutOfMemory;
            @memcpy(copy, raw);
            return switch (rn) {
                .bytes_t => Datum{ .bytes = copy },
                .string_t => Datum{ .string = copy },
                else => error.IncompatibleSchema,
            };
        },
        .fixed_t => |wf| {
            if (rn != .fixed_t or rn.fixed_t.size != wf.size) return error.IncompatibleSchema;
            const raw = try r.readSlice(wf.size);
            const copy = alloc.alloc(u8, wf.size) catch return error.OutOfMemory;
            @memcpy(copy, raw);
            return Datum{ .fixed = copy };
        },
        .enum_t => |we| {
            if (rn != .enum_t) return error.IncompatibleSchema;
            const re = rn.enum_t;
            const idx_i = try r.readInt();
            if (idx_i < 0 or @as(usize, @intCast(idx_i)) >= we.symbols.len) return error.InvalidEnumIndex;
            const wsym = we.symbols[@intCast(idx_i)];
            for (re.symbols, 0..) |rsym, ri| {
                if (std.mem.eql(u8, wsym, rsym)) {
                    return Datum{ .enum_sym = .{ .index = @intCast(ri), .symbol = rsym } };
                }
            }
            if (re.default_sym) |ds| {
                for (re.symbols, 0..) |rsym, ri| {
                    if (std.mem.eql(u8, ds, rsym)) {
                        return Datum{ .enum_sym = .{ .index = @intCast(ri), .symbol = rsym } };
                    }
                }
            }
            return error.IncompatibleSchema;
        },
        .array_t => |wel| {
            if (rn != .array_t) return error.IncompatibleSchema;
            const rel = rn.array_t;
            var total: usize = 0;
            var chunks: [32][]Datum = undefined;
            var chunk_cnt: usize = 0;
            while (true) {
                const hdr = try r.readBlockHeader();
                if (hdr.count == 0) break;
                if (chunk_cnt >= chunks.len) return error.Overflow;
                const sl = alloc.alloc(Datum, hdr.count) catch return error.OutOfMemory;
                for (0..hdr.count) |i| {
                    sl[i] = try resolveDatum(alloc, r, w_reg, wel, r_reg, rel);
                }
                chunks[chunk_cnt] = sl;
                chunk_cnt += 1;
                total += hdr.count;
            }
            const flat = alloc.alloc(Datum, total) catch return error.OutOfMemory;
            var off: usize = 0;
            for (chunks[0..chunk_cnt]) |ch| {
                @memcpy(flat[off .. off + ch.len], ch);
                off += ch.len;
            }
            return Datum{ .array = flat };
        },
        .map_t => |wval| {
            if (rn != .map_t) return error.IncompatibleSchema;
            const rval = rn.map_t;
            var total: usize = 0;
            var chunks: [32][]datum_mod.MapEntry = undefined;
            var chunk_cnt: usize = 0;
            while (true) {
                const hdr = try r.readBlockHeader();
                if (hdr.count == 0) break;
                if (chunk_cnt >= chunks.len) return error.Overflow;
                const sl = alloc.alloc(datum_mod.MapEntry, hdr.count) catch return error.OutOfMemory;
                for (0..hdr.count) |i| {
                    const rk = try r.readBytes();
                    const kcopy = alloc.alloc(u8, rk.len) catch return error.OutOfMemory;
                    @memcpy(kcopy, rk);
                    sl[i] = .{
                        .key = kcopy,
                        .val = try resolveDatum(alloc, r, w_reg, wval, r_reg, rval),
                    };
                }
                chunks[chunk_cnt] = sl;
                chunk_cnt += 1;
                total += hdr.count;
            }
            const flat = alloc.alloc(datum_mod.MapEntry, total) catch return error.OutOfMemory;
            var off: usize = 0;
            for (chunks[0..chunk_cnt]) |ch| {
                @memcpy(flat[off .. off + ch.len], ch);
                off += ch.len;
            }
            return Datum{ .map = flat };
        },
        .record_t => |wr| {
            if (rn != .record_t) return error.IncompatibleSchema;
            const rr = rn.record_t;
            const out_fields = alloc.alloc(?Datum, rr.fields.len) catch return error.OutOfMemory;
            @memset(out_fields, null);

            for (wr.fields) |wf| {
                var matched_idx: ?usize = null;
                for (rr.fields, 0..) |rf, ri| {
                    if (std.mem.eql(u8, wf.name, rf.name)) {
                        matched_idx = ri;
                        break;
                    }
                }
                if (matched_idx) |ri| {
                    out_fields[ri] = try resolveDatum(alloc, r, w_reg, wf.schema, r_reg, rr.fields[ri].schema);
                } else {
                    try skipDatum(r, w_reg, wf.schema);
                }
            }

            const final_fields = alloc.alloc(Datum, rr.fields.len) catch return error.OutOfMemory;
            for (rr.fields, 0..) |rf, ri| {
                if (out_fields[ri]) |val| {
                    final_fields[ri] = val;
                } else if (rf.default_val) |def_v| {
                    final_fields[ri] = def_v;
                } else {
                    return error.MissingRequiredField;
                }
            }
            return Datum{ .record = final_fields };
        },
        .union_t => unreachable,
    }
}
