const std = @import("std");

pub const METADATA_MARKER = "\xab\xcd\xefMaxMind.com";
pub const DATA_SECTION_SEPARATOR_LEN: usize = 16;

pub const DataType = enum(u8) {
    extended = 0,
    pointer = 1,
    utf8_string = 2,
    double = 3,
    bytes = 4,
    uint16 = 5,
    uint32 = 6,
    map = 7,
    int32 = 8,
    uint64 = 9,
    uint128 = 10,
    array = 11,
    data_cache_container = 12,
    end_marker = 13,
    boolean = 14,
    float = 15,
};

pub const MapEntry = struct {
    key: []const u8,
    val: MmdbVal,
};

pub const MmdbVal = union(enum) {
    utf8_string: []const u8,
    bytes: []const u8,
    double: f64,
    float: f32,
    uint16: u16,
    uint32: u32,
    int32: i32,
    uint64: u64,
    uint128: u128,
    boolean: bool,
    array: []MmdbVal,
    map: []MapEntry,

    pub fn getMapField(self: MmdbVal, key: []const u8) ?MmdbVal {
        switch (self) {
            .map => |entries| {
                for (entries) |e| {
                    if (std.mem.eql(u8, e.key, key)) return e.val;
                }
                return null;
            },
            else => return null,
        }
    }
};

pub const MmdbMetadata = struct {
    node_count: u32,
    record_size: u16, // 24, 28, or 32
    ip_version: u16, // 4 or 6
    build_epoch: u64,
    database_type: []const u8,
};

pub inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

pub fn hashMmdbVal(h_in: u64, val: MmdbVal) u64 {
    var h = h_in;
    switch (val) {
        .utf8_string => |s| {
            h = fnvMix(h, 0x02);
            for (s) |b| h = fnvMix(h, b);
        },
        .bytes => |bs| {
            h = fnvMix(h, 0x04);
            for (bs) |b| h = fnvMix(h, b);
        },
        .double => |d| h = fnvMix(fnvMix(h, 0x03), @bitCast(d)),
        .float => |f| h = fnvMix(fnvMix(h, 0x0F), @as(u32, @bitCast(f))),
        .uint16 => |u| h = fnvMix(fnvMix(h, 0x05), u),
        .uint32 => |u| h = fnvMix(fnvMix(h, 0x06), u),
        .int32 => |i| h = fnvMix(fnvMix(h, 0x08), @as(u32, @bitCast(i))),
        .uint64 => |u| h = fnvMix(fnvMix(h, 0x09), u),
        .uint128 => |u| {
            h = fnvMix(h, 0x0A);
            h = fnvMix(h, @truncate(u));
            h = fnvMix(h, @truncate(u >> 64));
        },
        .boolean => |b| h = fnvMix(fnvMix(h, 0x0E), if (b) @as(u64, 1) else 0),
        .array => |arr| {
            h = fnvMix(fnvMix(h, 0x0B), arr.len);
            for (arr) |item| h = hashMmdbVal(h, item);
        },
        .map => |entries| {
            h = fnvMix(fnvMix(h, 0x07), entries.len);
            for (entries) |e| {
                for (e.key) |b| h = fnvMix(h, b);
                h = hashMmdbVal(h, e.val);
            }
        },
    }
    return h;
}
