// Bitmask N-Queens solver counting valid placements for N = 4..11.

fn solveQueens(all_mask: u32, cols: u32, diag1: u32, diag2: u32) u32 {
    if (cols == all_mask) return 1;
    var count: u32 = 0;
    var avail = all_mask & ~(cols | diag1 | diag2);
    while (avail != 0) {
        const bit = avail & (0 -% avail);
        avail ^= bit;
        count +%= solveQueens(all_mask, cols | bit, (diag1 | bit) << 1, (diag2 | bit) >> 1);
    }
    return count;
}

export fn benchmark() u32 {
    var counts: [12]u32 = undefined;
    var saved: [12]u32 = undefined;

    for (0..12) |i| counts[i] = 0;
    for (4..12) |n| {
        const mask: u32 = (@as(u32, 1) << @as(u5, @intCast(n))) -% 1;
        counts[n] = solveQueens(mask, 0, 0, 0);
    }

    @memcpy(saved[0..12], counts[0..12]);

    var hash: u32 = 0x243F_6A88;
    for (0..12) |i| {
        hash = (hash *% 16777619) ^ saved[i];
    }
    return hash;
}
