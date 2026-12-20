const std = @import("std");
const vec = @import("vectors.zig");
const knn = @import("knn_graph.zig");
const nsg = @import("nsg.zig");

const NUM_BASE: usize = 1024;
const NUM_QUERIES: usize = 128;
const TOP_K: usize = 10;

// 8 MiB deterministic static scratch arena (reset cleanly on every benchmark() call)
var g_arena: [8 * 1024 * 1024]u8 align(16) = undefined;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

fn computeRecall(approx: []const vec.Neighbor, exact: []const vec.Neighbor) u32 {
    var hits: u32 = 0;
    for (approx) |a| {
        for (exact) |e| {
            if (a.id == e.id) {
                hits += 1;
                break;
            }
        }
    }
    return hits;
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&g_arena);
    const alloc = fba.allocator();

    var checksum: u64 = 0xcbf29ce484222325;

    // 1. Generate clustered 32-dim vector dataset (1024 base vectors, 128 queries)
    const ds = vec.generateDataset(alloc, NUM_BASE, NUM_QUERIES, 0x4E53_475F_3230_3139) catch unreachable;

    // 2. Build initial approximate kNN seed graph via NN-Descent
    const seed_knn = knn.buildNnDescent(alloc, &ds, 20, 6, 0x4E4E_4445_5343_0001) catch unreachable;
    checksum = fnvMix(checksum, seed_knn.total_updates);
    checksum = fnvMix(checksum, seed_knn.dist_evals);

    // 3. Construct full NSG index (Navigating Node + Trajectory + MRNG Prune + InterInsert + DFS TreeGrow)
    var built = nsg.NsgIndex.build(alloc, &ds, &seed_knn, .{
        .r_max = 24,
        .l_build = 40,
        .c_max = 80,
    }) catch unreachable;

    const stats = built.stats;
    checksum = fnvMix(checksum, stats.nav_node);
    checksum = fnvMix(checksum, stats.total_edges);
    checksum = fnvMix(checksum, stats.max_out_degree);
    checksum = fnvMix(checksum, stats.min_out_degree);
    checksum = fnvMix(checksum, stats.tree_repairs);
    checksum = fnvMix(checksum, stats.reachable_nodes);

    // Hash full adjacency list structure deterministically with Wyhash
    var adj_hasher = std.hash.Wyhash.init(0x4E53_475F_4144_4A00);
    for (0..ds.n) |u| {
        const nbs = built.index.neighborsOf(u);
        adj_hasher.update(std.mem.sliceAsBytes(nbs));
    }
    checksum = fnvMix(checksum, adj_hasher.final());

    // 4. Execute 128 top-10 ANN queries across two beam regimes (L=32 and L=48)
    //    and verify true Recall@10 against brute-force ground truth on 32 queries
    var approx_res: [TOP_K]vec.Neighbor = undefined;
    var exact_res: [TOP_K]vec.Neighbor = undefined;
    var total_hops: u64 = 0;
    var total_evals: u64 = 0;
    var recall_hits: u64 = 0;

    for ([_]usize{ 32, 48 }) |beam_l| {
        for (0..NUM_QUERIES) |qi| {
            const qv = ds.queryVec(qi);
            const qstats = built.index.search(&ds, qv, beam_l, &approx_res);
            total_hops += qstats.hops;
            total_evals += qstats.dist_evals;

            for (approx_res) |hit| {
                checksum = fnvMix(checksum, hit.id);
                // Quantized squared distance (1/1024 precision) for bit-stable verification
                const qd: u64 = @intFromFloat(std.math.clamp(std.math.round(hit.dist * 1024.0), 0.0, 1e12));
                checksum = fnvMix(checksum, qd);
            }

            if (beam_l == 48 and qi < 32) {
                vec.bruteForceTopK(&ds, qv, &exact_res);
                recall_hits += computeRecall(&approx_res, &exact_res);
            }
        }
    }

    checksum = fnvMix(checksum, total_hops);
    checksum = fnvMix(checksum, total_evals);
    checksum = fnvMix(checksum, recall_hits);

    return checksum;
}
