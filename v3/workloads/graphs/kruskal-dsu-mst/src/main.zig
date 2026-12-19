const std = @import("std");
const mst = @import("mst.zig");
const gen = @import("generators.zig");

var arena_buf: [2560 * 1024]u8 align(16) = undefined;

fn mixU64(hasher: *std.hash.Fnv1a_64, v: u64) void {
    var bytes: [8]u8 = undefined;
    std.mem.writeInt(u64, &bytes, v, .little);
    hasher.update(&bytes);
}

fn runCase(alloc: std.mem.Allocator, inst: gen.Instance, hasher: *std.hash.Fnv1a_64) void {
    const rep = mst.solveAndVerify(alloc, inst.n, inst.edges, inst.cross_check) catch unreachable;
    mixU64(hasher, rep.total_weight);
    mixU64(hasher, rep.tree_edges);
    mixU64(hasher, rep.components);
    mixU64(hasher, rep.bottleneck_sum);
    mixU64(hasher, rep.mst_hash);
}

export fn benchmark() u64 {
    var hasher = std.hash.Fnv1a_64.init();
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);

    for (0..2) |round| {
        const seed: u64 = 0x736f6d6570736575 ^ (@as(u64, round) *% 0x9e3779b97f4a7c15);

        fba.reset();
        runCase(fba.allocator(), gen.genGridChords(fba.allocator(), seed, 28, 28) catch unreachable, &hasher);

        fba.reset();
        runCase(fba.allocator(), gen.genClusterForest(fba.allocator(), seed + 1, 14, 60) catch unreachable, &hasher);

        fba.reset();
        runCase(fba.allocator(), gen.genHeavyTieExpander(fba.allocator(), seed + 2, 700, 6) catch unreachable, &hasher);

        fba.reset();
        runCase(fba.allocator(), gen.genWideWeightSparse(fba.allocator(), seed + 3, 1200, 4800) catch unreachable, &hasher);
    }

    return hasher.final();
}
