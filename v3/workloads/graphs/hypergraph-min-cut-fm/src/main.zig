const std = @import("std");
const fm = @import("fm_partitioner.zig");
const gen = @import("generators.zig");

var arena_buf: [3072 * 1024]u8 align(16) = undefined;

fn mixU64(hasher: *std.hash.Fnv1a_64, v: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, v, .little);
    hasher.update(&bytes);
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);

    for (0..2) |round| {
        const seed: u64 = 0xc6a4a7935bd1e995 ^ (@as(u64, round) *% 0x9e3779b97f4a7c15);

        fba.reset();
        const hg1 = gen.genMeshBusNetlist(fba.allocator(), seed, 22, 22) catch unreachable;
        const r1 = fm.solve(fba.allocator(), &hg1, seed ^ 0x11) catch unreachable;
        mixU64(&hasher, r1.initial_cut);
        mixU64(&hasher, r1.final_cut);
        mixU64(&hasher, r1.w0);
        mixU64(&hasher, r1.passes);
        mixU64(&hasher, r1.total_moves);
        mixU64(&hasher, r1.simd_sig);

        fba.reset();
        const hg2 = gen.genClusteredCircuit(fba.allocator(), seed + 7, 8, 64) catch unreachable;
        const r2 = fm.solve(fba.allocator(), &hg2, seed ^ 0x22) catch unreachable;
        mixU64(&hasher, r2.initial_cut);
        mixU64(&hasher, r2.final_cut);
        mixU64(&hasher, r2.w0);
        mixU64(&hasher, r2.passes);
        mixU64(&hasher, r2.simd_sig);

        fba.reset();
        const hg3 = gen.genRandomHypergraph(fba.allocator(), seed + 19, 420, 900) catch unreachable;
        const r3 = fm.solve(fba.allocator(), &hg3, seed ^ 0x33) catch unreachable;
        mixU64(&hasher, r3.initial_cut);
        mixU64(&hasher, r3.final_cut);
        mixU64(&hasher, r3.w0);
        mixU64(&hasher, r3.passes);
        mixU64(&hasher, r3.simd_sig);
    }

    return hasher.final();
}
