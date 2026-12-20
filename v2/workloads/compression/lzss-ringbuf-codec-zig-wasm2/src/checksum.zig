const crc32_table: [256]u32 = blk: {
    @setEvalBranchQuota(4096);
    var table: [256]u32 = undefined;
    for (0..256) |i| {
        var c: u32 = @intCast(i);
        for (0..8) |_| {
            if ((c & 1) != 0) {
                c = 0xEDB8_8320 ^ (c >> 1);
            } else {
                c >>= 1;
            }
        }
        table[i] = c;
    }
    break :blk table;
};

pub fn crc32Update(crc: u32, data: []const u8) u32 {
    var c = ~crc;
    for (data) |b| {
        c = crc32_table[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return ~c;
}

pub fn fnv1aUpdate(initial: u64, data: []const u8) u64 {
    var h = initial;
    for (data) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}
