const std = @import("std");

pub const MapEntry = struct {
    key: []const u8,
    val: Datum,
};

pub const UnionVal = struct {
    branch: u32,
    payload: *const Datum,
};

pub const Datum = union(enum) {
    null_val: void,
    boolean: bool,
    int: i32,
    long: i64,
    float: f32,
    double: f64,
    bytes: []const u8,
    string: []const u8,
    fixed: []const u8,
    enum_sym: struct {
        index: u32,
        symbol: []const u8,
    },
    array: []const Datum,
    map: []const MapEntry,
    union_val: UnionVal,
    record: []const Datum,
};

pub fn datumEql(a: Datum, b: Datum) bool {
    const tag_a = std.meta.activeTag(a);
    const tag_b = std.meta.activeTag(b);
    if (tag_a != tag_b) return false;
    return switch (a) {
        .null_val => true,
        .boolean => |v| v == b.boolean,
        .int => |v| v == b.int,
        .long => |v| v == b.long,
        .float => |v| @as(u32, @bitCast(v)) == @as(u32, @bitCast(b.float)),
        .double => |v| @as(u64, @bitCast(v)) == @as(u64, @bitCast(b.double)),
        .bytes => |v| std.mem.eql(u8, v, b.bytes),
        .string => |v| std.mem.eql(u8, v, b.string),
        .fixed => |v| std.mem.eql(u8, v, b.fixed),
        .enum_sym => |v| v.index == b.enum_sym.index and std.mem.eql(u8, v.symbol, b.enum_sym.symbol),
        .array => |arr| {
            if (arr.len != b.array.len) return false;
            for (arr, b.array) |x, y| {
                if (!datumEql(x, y)) return false;
            }
            return true;
        },
        .map => |m| {
            if (m.len != b.map.len) return false;
            for (m, b.map) |x, y| {
                if (!std.mem.eql(u8, x.key, y.key) or !datumEql(x.val, y.val)) return false;
            }
            return true;
        },
        .union_val => |u| u.branch == b.union_val.branch and datumEql(u.payload.*, b.union_val.payload.*),
        .record => |rec| {
            if (rec.len != b.record.len) return false;
            for (rec, b.record) |x, y| {
                if (!datumEql(x, y)) return false;
            }
            return true;
        },
    };
}

fn hashInt(h: *std.hash.Fnv1a_64, v: u64) void {
    var buf: [8]u8 = undefined;
    std.mem.writeInt(u64, &buf, v, .little);
    h.update(&buf);
}

pub fn hashDatum(d: Datum, h: *std.hash.Fnv1a_64) void {
    hashInt(h, @intFromEnum(std.meta.activeTag(d)));
    switch (d) {
        .null_val => {},
        .boolean => |v| hashInt(h, if (v) 1 else 0),
        .int => |v| hashInt(h, @as(u64, @bitCast(@as(i64, v)))),
        .long => |v| hashInt(h, @bitCast(v)),
        .float => |v| hashInt(h, @as(u32, @bitCast(v))),
        .double => |v| hashInt(h, @bitCast(v)),
        .bytes => |s| {
            hashInt(h, s.len);
            h.update(s);
        },
        .string => |s| {
            hashInt(h, s.len);
            h.update(s);
        },
        .fixed => |s| {
            hashInt(h, s.len);
            h.update(s);
        },
        .enum_sym => |e| {
            hashInt(h, e.index);
            h.update(e.symbol);
        },
        .array => |arr| {
            hashInt(h, arr.len);
            for (arr) |el| hashDatum(el, h);
        },
        .map => |m| {
            hashInt(h, m.len);
            for (m) |kv| {
                hashInt(h, kv.key.len);
                h.update(kv.key);
                hashDatum(kv.val, h);
            }
        },
        .union_val => |u| {
            hashInt(h, u.branch);
            hashDatum(u.payload.*, h);
        },
        .record => |rec| {
            hashInt(h, rec.len);
            for (rec) |f| hashDatum(f, h);
        },
    }
}
