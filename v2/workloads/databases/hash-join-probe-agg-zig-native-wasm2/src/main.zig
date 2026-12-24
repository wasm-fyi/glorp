// Open-addressed integer hash join build on a dimension relation and probe aggregation over a fact stream.

inline fn hashKey(k: u32) u32 {
    return (k *% 0x9E37_79B1) ^ (k >> 16);
}

export fn benchmark() u32 {
    const cap: usize = 256;
    const mask: usize = cap - 1;
    const dim_rows: usize = 140;
    const fact_rows: usize = 1024;
    const num_groups: usize = 16;

    var keys: [cap]u32 = @splat(0);
    var vals: [cap]u32 = @splat(0);
    var groups: [cap]u8 = @splat(0);

    // Build phase: insert dimension keys (nonzero) with weight and group id
    var rng: u32 = 0x4A5B_6C7D;
    for (0..dim_rows) |i| {
        rng = rng *% 1664525 +% 1013904223;
        const k: u32 = ((rng >> 16) % 400) + 1;
        var slot: usize = hashKey(k) & mask;
        while (keys[slot] != 0 and keys[slot] != k) {
            slot = (slot + 1) & mask;
        }
        keys[slot] = k;
        vals[slot] = @as(u32, @intCast((i * 13) % 97)) + 5;
        groups[slot] = @intCast(i & (num_groups - 1));
    }

    // Snapshot dimension value table into a working copy
    var vals_copy: [cap]u32 = undefined;
    @memcpy(&vals_copy, &vals);

    // Probe phase: stream fact rows and accumulate grouped sums
    var group_sums: [num_groups]u32 = @splat(0);
    var hits: u32 = 0;

    for (0..fact_rows) |_| {
        rng = rng *% 1664525 +% 1013904223;
        const fk: u32 = ((rng >> 16) % 420) + 1;
        const qty: u32 = ((rng >> 8) & 15) + 1;

        var slot: usize = hashKey(fk) & mask;
        while (keys[slot] != 0) {
            if (keys[slot] == fk) {
                hits +%= 1;
                group_sums[groups[slot]] +%= vals_copy[slot] *% qty;
                break;
            }
            slot = (slot + 1) & mask;
        }
    }

    var digest: u32 = hits *% 0x9E37_79B9;
    for (0..num_groups) |g| {
        digest ^= group_sums[g];
        digest *%= 0x0100_0193;
    }
    return digest;
}
