const std = @import("std");

pub const ContigPair = struct {
    a: []u8,
    b: []u8,
};

pub fn synthContigPair(
    alloc: std.mem.Allocator,
    seed: u64,
    target_len: usize,
) !ContigPair {
    const bases = [4]u8{ 'A', 'C', 'G', 'T' };
    var prng = std.Random.SplitMix64.init(seed);

    const a = try alloc.alloc(u8, target_len);
    for (0..target_len) |i| {
        a[i] = bases[@as(usize, @intCast(prng.next() & 3))];
    }

    // Mutate contig A into contig B with substitutions, microsatellite expansion, and deletions
    var b_list: std.ArrayListUnmanaged(u8) = .empty;
    try b_list.ensureTotalCapacity(alloc, target_len + 128);

    var i: usize = 0;
    while (i < target_len) {
        const r = prng.next() % 100;
        if (r < 82) {
            try b_list.append(alloc, a[i]);
            i += 1;
        } else if (r < 91) {
            // Transition or transversion
            const orig = a[i];
            const alt = prng.next();
            const mut: u8 = if ((alt & 3) == 0)
                (if (orig == 'A' or orig == 'G') (if ((alt & 4) != 0) 'C' else 'T') else (if ((alt & 4) != 0) 'A' else 'G'))
            else switch (orig) {
                'A' => 'G',
                'G' => 'A',
                'C' => 'T',
                else => 'C',
            };
            try b_list.append(alloc, mut);
            i += 1;
        } else if (r < 96) {
            // Deletion of 1..6 bases
            const del = 1 + @as(usize, @intCast(prng.next() % 6));
            i = @min(target_len, i + del);
        } else {
            // Insertion of 1..5 bases
            const ins = 1 + @as(usize, @intCast(prng.next() % 5));
            for (0..ins) |_| {
                try b_list.append(alloc, bases[@as(usize, @intCast(prng.next() & 3))]);
            }
        }
    }

    return .{
        .a = a,
        .b = try b_list.toOwnedSlice(alloc),
    };
}
