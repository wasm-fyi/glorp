const std = @import("std");

// ECMA-182 CRC-64 reflected polynomial (XZ Utils standard)
const ECMA182_POLY: u64 = 0xC96C5795D7870F42;

const crc64_table: [256]u64 = blk: {
    @setEvalBranchQuota(10000);
    var tbl: [256]u64 = undefined;
    for (0..256) |i| {
        var r: u64 = @intCast(i);
        for (0..8) |_| {
            if ((r & 1) != 0) {
                r = (r >> 1) ^ ECMA182_POLY;
            } else {
                r >>= 1;
            }
        }
        tbl[i] = r;
    }
    break :blk tbl;
};

pub fn crc64Update(initial: u64, data: []const u8) u64 {
    var crc = ~initial;
    for (data) |b| {
        const idx: usize = @intCast((crc ^ b) & 0xFF);
        crc = crc64_table[idx] ^ (crc >> 8);
    }
    return ~crc;
}

pub fn crc64(data: []const u8) u64 {
    return crc64Update(0, data);
}
