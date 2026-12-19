const std = @import("std");
const wire = @import("wire.zig");

pub const ColumnError = wire.WireError || error{
    InvalidTypeName,
    TypeMismatch,
    InvalidColumnLength,
};

pub const DataType = union(enum) {
    uint32,
    uint64,
    int64,
    float64,
    string,
    nullable: *const DataType,
    array: *const DataType,
    low_cardinality: *const DataType,
    map: struct {
        key: *const DataType,
        val: *const DataType,
    },

    pub fn formatTypeName(self: DataType, w: *wire.WireWriter) !void {
        switch (self) {
            .uint32 => try w.writeBytes("UInt32"),
            .uint64 => try w.writeBytes("UInt64"),
            .int64 => try w.writeBytes("Int64"),
            .float64 => try w.writeBytes("Float64"),
            .string => try w.writeBytes("String"),
            .nullable => |inner| {
                try w.writeBytes("Nullable(");
                try inner.formatTypeName(w);
                try w.writeU8(')');
            },
            .array => |inner| {
                try w.writeBytes("Array(");
                try inner.formatTypeName(w);
                try w.writeU8(')');
            },
            .low_cardinality => |inner| {
                try w.writeBytes("LowCardinality(");
                try inner.formatTypeName(w);
                try w.writeU8(')');
            },
            .map => |m| {
                try w.writeBytes("Map(");
                try m.key.formatTypeName(w);
                try w.writeBytes(", ");
                try m.val.formatTypeName(w);
                try w.writeU8(')');
            },
        }
    }

    pub fn eql(a: DataType, b: DataType) bool {
        const ta = std.meta.activeTag(a);
        const tb = std.meta.activeTag(b);
        if (ta != tb) return false;
        return switch (a) {
            .uint32, .uint64, .int64, .float64, .string => true,
            .nullable => |ia| ia.eql(b.nullable.*),
            .array => |ia| ia.eql(b.array.*),
            .low_cardinality => |ia| ia.eql(b.low_cardinality.*),
            .map => |ma| ma.key.eql(b.map.key.*) and ma.val.eql(b.map.val.*),
        };
    }
};

pub fn parseTypeName(gpa: std.mem.Allocator, raw: []const u8) ColumnError!*const DataType {
    const s = std.mem.trim(u8, raw, " \t");
    const node = try gpa.create(DataType);
    if (std.mem.eql(u8, s, "UInt32")) {
        node.* = .uint32;
        return node;
    } else if (std.mem.eql(u8, s, "UInt64")) {
        node.* = .uint64;
        return node;
    } else if (std.mem.eql(u8, s, "Int64")) {
        node.* = .int64;
        return node;
    } else if (std.mem.eql(u8, s, "Float64")) {
        node.* = .float64;
        return node;
    } else if (std.mem.eql(u8, s, "String")) {
        node.* = .string;
        return node;
    } else if (std.mem.startsWith(u8, s, "Nullable(") and s[s.len - 1] == ')') {
        const inner = try parseTypeName(gpa, s[9 .. s.len - 1]);
        node.* = .{ .nullable = inner };
        return node;
    } else if (std.mem.startsWith(u8, s, "Array(") and s[s.len - 1] == ')') {
        const inner = try parseTypeName(gpa, s[6 .. s.len - 1]);
        node.* = .{ .array = inner };
        return node;
    } else if (std.mem.startsWith(u8, s, "LowCardinality(") and s[s.len - 1] == ')') {
        const inner = try parseTypeName(gpa, s[15 .. s.len - 1]);
        node.* = .{ .low_cardinality = inner };
        return node;
    } else if (std.mem.startsWith(u8, s, "Map(") and s[s.len - 1] == ')') {
        const inside = s[4 .. s.len - 1];
        var depth: usize = 0;
        var split_idx: ?usize = null;
        for (inside, 0..) |ch, idx| {
            if (ch == '(') depth += 1 else if (ch == ')') depth -= 1 else if (ch == ',' and depth == 0) {
                split_idx = idx;
                break;
            }
        }
        const comma = split_idx orelse return error.InvalidTypeName;
        const k = try parseTypeName(gpa, inside[0..comma]);
        const v = try parseTypeName(gpa, inside[comma + 1 ..]);
        node.* = .{ .map = .{ .key = k, .val = v } };
        return node;
    }
    return error.InvalidTypeName;
}

pub const ColumnData = union(enum) {
    uint32: []u32,
    uint64: []u64,
    int64: []i64,
    float64: []f64,
    string: [][]const u8,
    nullable: struct {
        null_map: []u8,
        inner: *ColumnData,
    },
    array: struct {
        offsets: []u64,
        elements: *ColumnData,
    },
    low_cardinality: struct {
        dict: *ColumnData, // index 0 is sentinel/null/default
        indices: []u32,
        has_nulls: bool,
    },
    map: struct {
        offsets: []u64,
        keys: *ColumnData,
        values: *ColumnData,
    },

    pub fn rowCount(self: *const ColumnData) usize {
        return switch (self.*) {
            .uint32 => |s| s.len,
            .uint64 => |s| s.len,
            .int64 => |s| s.len,
            .float64 => |s| s.len,
            .string => |s| s.len,
            .nullable => |n| n.null_map.len,
            .array => |a| a.offsets.len,
            .low_cardinality => |lc| lc.indices.len,
            .map => |m| m.offsets.len,
        };
    }
};

pub const Column = struct {
    name: []const u8,
    dtype: *const DataType,
    data: *ColumnData,
};

pub const NativeBlock = struct {
    rows: usize,
    columns: []Column,
};

pub fn writeColumnData(w: *wire.WireWriter, dtype: *const DataType, data: *const ColumnData) !void {
    switch (dtype.*) {
        .uint32 => {
            if (data.* != .uint32) return error.TypeMismatch;
            for (data.uint32) |v| try w.writeU32(v);
        },
        .uint64 => {
            if (data.* != .uint64) return error.TypeMismatch;
            for (data.uint64) |v| try w.writeU64(v);
        },
        .int64 => {
            if (data.* != .int64) return error.TypeMismatch;
            for (data.int64) |v| try w.writeI64(v);
        },
        .float64 => {
            if (data.* != .float64) return error.TypeMismatch;
            for (data.float64) |v| try w.writeF64(v);
        },
        .string => {
            if (data.* != .string) return error.TypeMismatch;
            for (data.string) |s| try w.writeStr(s);
        },
        .nullable => |inner_dt| {
            if (data.* != .nullable) return error.TypeMismatch;
            try w.writeBytes(data.nullable.null_map);
            try writeColumnData(w, inner_dt, data.nullable.inner);
        },
        .array => |elem_dt| {
            if (data.* != .array) return error.TypeMismatch;
            for (data.array.offsets) |off| try w.writeU64(off);
            try writeColumnData(w, elem_dt, data.array.elements);
        },
        .low_cardinality => |inner_dt| {
            if (data.* != .low_cardinality) return error.TypeMismatch;
            const lc = data.low_cardinality;
            const dict_len = lc.dict.rowCount();
            // ClickHouse LowCardinality serialization header:
            // 1) KeysSerializationVersion = 1 (u64)
            try w.writeU64(1);
            // 2) SerializationType flags (u64): key_width in low 8 bits + NeedGlobalDictionaryBit(0x100)? No, inline dict uses HasAdditionalKeysBit(0x200) | NeedUpdateDictionaryBit(0x400)
            const key_type: u64 = if (dict_len <= 256) 0 else if (dict_len <= 65536) 1 else 2;
            const flags: u64 = key_type | 0x200 | 0x400;
            try w.writeU64(flags);
            // 3) Dictionary size (u64) + dictionary column values
            try w.writeU64(@intCast(dict_len));
            // For LowCardinality(Nullable(T)), ClickHouse serializes dictionary as inner T (with sentinel at index 0)
            const dict_wire_dt = if (inner_dt.* == .nullable) inner_dt.nullable else inner_dt;
            try writeColumnData(w, dict_wire_dt, lc.dict);
            // 4) Index count (u64) + packed indices
            try w.writeU64(@intCast(lc.indices.len));
            if (key_type == 0) {
                for (lc.indices) |idx| try w.writeU8(@intCast(idx));
            } else if (key_type == 1) {
                for (lc.indices) |idx| try w.writeU16(@intCast(idx));
            } else {
                for (lc.indices) |idx| try w.writeU32(idx);
            }
        },
        .map => |m| {
            if (data.* != .map) return error.TypeMismatch;
            for (data.map.offsets) |off| try w.writeU64(off);
            try writeColumnData(w, m.key, data.map.keys);
            try writeColumnData(w, m.val, data.map.values);
        },
    }
}

pub fn readColumnData(gpa: std.mem.Allocator, r: *wire.WireReader, dtype: *const DataType, rows: usize) ColumnError!*ColumnData {
    const node = try gpa.create(ColumnData);
    switch (dtype.*) {
        .uint32 => {
            const arr = try gpa.alloc(u32, rows);
            for (arr) |*slot| slot.* = try r.readU32();
            node.* = .{ .uint32 = arr };
        },
        .uint64 => {
            const arr = try gpa.alloc(u64, rows);
            for (arr) |*slot| slot.* = try r.readU64();
            node.* = .{ .uint64 = arr };
        },
        .int64 => {
            const arr = try gpa.alloc(i64, rows);
            for (arr) |*slot| slot.* = try r.readI64();
            node.* = .{ .int64 = arr };
        },
        .float64 => {
            const arr = try gpa.alloc(f64, rows);
            for (arr) |*slot| slot.* = try r.readF64();
            node.* = .{ .float64 = arr };
        },
        .string => {
            const arr = try gpa.alloc([]const u8, rows);
            for (arr) |*slot| slot.* = try r.readStr();
            node.* = .{ .string = arr };
        },
        .nullable => |inner_dt| {
            const nmap_raw = try r.readSlice(rows);
            const nmap = try gpa.alloc(u8, rows);
            @memcpy(nmap, nmap_raw);
            const inner = try readColumnData(gpa, r, inner_dt, rows);
            node.* = .{ .nullable = .{ .null_map = nmap, .inner = inner } };
        },
        .array => |elem_dt| {
            const offs = try gpa.alloc(u64, rows);
            var prev: u64 = 0;
            for (offs) |*slot| {
                const cur = try r.readU64();
                if (cur < prev) return error.InvalidColumnLength;
                prev = cur;
                slot.* = cur;
            }
            const total_elems: usize = if (rows == 0) 0 else @intCast(offs[rows - 1]);
            const elems = try readColumnData(gpa, r, elem_dt, total_elems);
            node.* = .{ .array = .{ .offsets = offs, .elements = elems } };
        },
        .low_cardinality => |inner_dt| {
            if (rows == 0) {
                const empty_dict = try readColumnData(gpa, r, if (inner_dt.* == .nullable) inner_dt.nullable else inner_dt, 0);
                node.* = .{ .low_cardinality = .{ .dict = empty_dict, .indices = &.{}, .has_nulls = inner_dt.* == .nullable } };
                return node;
            }
            const keys_ver = try r.readU64();
            if (keys_ver != 1) return error.InvalidColumnLength;
            const flags = try r.readU64();
            const key_type = flags & 0xFF;
            const dict_sz: usize = @intCast(try r.readU64());
            const dict_wire_dt = if (inner_dt.* == .nullable) inner_dt.nullable else inner_dt;
            const dict = try readColumnData(gpa, r, dict_wire_dt, dict_sz);
            const idx_count: usize = @intCast(try r.readU64());
            if (idx_count != rows) return error.InvalidColumnLength;
            const indices = try gpa.alloc(u32, idx_count);
            for (indices) |*slot| {
                const idx: u32 = switch (key_type) {
                    0 => try r.readU8(),
                    1 => try r.readU16(),
                    2 => try r.readU32(),
                    else => return error.InvalidColumnLength,
                };
                if (idx >= dict_sz) return error.InvalidColumnLength;
                slot.* = idx;
            }
            node.* = .{ .low_cardinality = .{
                .dict = dict,
                .indices = indices,
                .has_nulls = inner_dt.* == .nullable,
            } };
        },
        .map => |m| {
            const offs = try gpa.alloc(u64, rows);
            var prev: u64 = 0;
            for (offs) |*slot| {
                const cur = try r.readU64();
                if (cur < prev) return error.InvalidColumnLength;
                prev = cur;
                slot.* = cur;
            }
            const total_pairs: usize = if (rows == 0) 0 else @intCast(offs[rows - 1]);
            const keys = try readColumnData(gpa, r, m.key, total_pairs);
            const vals = try readColumnData(gpa, r, m.val, total_pairs);
            node.* = .{ .map = .{ .offsets = offs, .keys = keys, .values = vals } };
        },
    }
    return node;
}

pub fn serializeNativeBlock(gpa: std.mem.Allocator, blk: NativeBlock) ![]u8 {
    var w = wire.WireWriter.init(gpa);
    // ClickHouse BlockInfo: field 1 (is_overflows=0), field 2 (bucket_num=-1), field 0 (end)
    try w.writeVarUInt(1);
    try w.writeU8(0);
    try w.writeVarUInt(2);
    try w.writeI32(-1);
    try w.writeVarUInt(0);

    try w.writeVarUInt(@intCast(blk.columns.len));
    try w.writeVarUInt(@intCast(blk.rows));

    var tname_w = wire.WireWriter.init(gpa);
    for (blk.columns) |col| {
        try w.writeStr(col.name);
        tname_w.buf.clearRetainingCapacity();
        try col.dtype.formatTypeName(&tname_w);
        try w.writeStr(tname_w.items());
        try writeColumnData(&w, col.dtype, col.data);
    }
    return try w.buf.toOwnedSlice(gpa);
}

pub fn deserializeNativeBlock(gpa: std.mem.Allocator, raw: []const u8) ColumnError!NativeBlock {
    var r = wire.WireReader.init(raw);
    // Read BlockInfo fields until field 0
    while (true) {
        const fnum = try r.readVarUInt();
        if (fnum == 0) break;
        if (fnum == 1) {
            _ = try r.readU8();
        } else if (fnum == 2) {
            _ = try r.readI32();
        } else {
            return error.InvalidColumnLength;
        }
    }

    const ncols: usize = @intCast(try r.readVarUInt());
    const nrows: usize = @intCast(try r.readVarUInt());
    const cols = try gpa.alloc(Column, ncols);
    for (cols) |*col| {
        const cname = try r.readStr();
        const tname = try r.readStr();
        const dt = try parseTypeName(gpa, tname);
        const cdata = try readColumnData(gpa, &r, dt, nrows);
        if (cdata.rowCount() != nrows) return error.InvalidColumnLength;
        col.* = .{ .name = cname, .dtype = dt, .data = cdata };
    }
    if (r.remaining() != 0) return error.InvalidColumnLength;
    return .{ .rows = nrows, .columns = cols };
}

pub fn columnDataEql(a: *const ColumnData, b: *const ColumnData) bool {
    if (std.meta.activeTag(a.*) != std.meta.activeTag(b.*)) return false;
    switch (a.*) {
        .uint32 => |xs| return std.mem.eql(u32, xs, b.uint32),
        .uint64 => |xs| return std.mem.eql(u64, xs, b.uint64),
        .int64 => |xs| return std.mem.eql(i64, xs, b.int64),
        .float64 => |xs| {
            if (xs.len != b.float64.len) return false;
            for (xs, b.float64) |x, y| {
                if (@as(u64, @bitCast(x)) != @as(u64, @bitCast(y))) return false;
            }
            return true;
        },
        .string => |xs| {
            if (xs.len != b.string.len) return false;
            for (xs, b.string) |x, y| {
                if (!std.mem.eql(u8, x, y)) return false;
            }
            return true;
        },
        .nullable => |na| {
            return std.mem.eql(u8, na.null_map, b.nullable.null_map) and columnDataEql(na.inner, b.nullable.inner);
        },
        .array => |aa| {
            return std.mem.eql(u64, aa.offsets, b.array.offsets) and columnDataEql(aa.elements, b.array.elements);
        },
        .low_cardinality => |la| {
            return la.has_nulls == b.low_cardinality.has_nulls and
                std.mem.eql(u32, la.indices, b.low_cardinality.indices) and
                columnDataEql(la.dict, b.low_cardinality.dict);
        },
        .map => |ma| {
            return std.mem.eql(u64, ma.offsets, b.map.offsets) and
                columnDataEql(ma.keys, b.map.keys) and
                columnDataEql(ma.values, b.map.values);
        },
    }
}
