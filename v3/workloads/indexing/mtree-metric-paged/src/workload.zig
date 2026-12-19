const std = @import("std");
const metric = @import("metric.zig");
const mtree = @import("mtree.zig");

const NUM_POINTS: usize = 896;
const NUM_QUERIES: usize = 48;
const TOP_K: usize = 10;

inline fn fnvMix(h: u64, v: u64) u64 {
    return (h ^ v) *% 0x100000001b3;
}

pub fn runWorkload(alloc: std.mem.Allocator) !u64 {
    metric.resetMetrics();

    const ds = try metric.generateDataset(alloc, NUM_POINTS, NUM_QUERIES, 0x4D545245_455F3139);
    var tree = try mtree.MTree.init(alloc, 512);

    for (0..NUM_POINTS) |i| {
        try tree.insert(@as(u32, @intCast(i)), &ds.points[i]);
    }

    var h: u64 = 0xcbf29ce484222325;
    h = fnvMix(h, tree.size);
    h = fnvMix(h, tree.height);
    h = fnvMix(h, tree.splits);
    h = fnvMix(h, tree.pager.num_pages);
    h = fnvMix(h, tree.pager.digest());
    h = fnvMix(h, metric.g_dist_evals);

    // Reset distance counters to measure query-phase triangle-inequality pruning
    metric.resetMetrics();

    var range_mismatches: u64 = 0;
    var knn_mismatches: u64 = 0;
    var total_range_hits: u64 = 0;

    // 1. Triangle-inequality pruned Range Queries across two radii
    const radii = [_]f32{ 1.8, 2.6 };
    for (radii) |rq| {
        for (0..NUM_QUERIES) |qi| {
            const q = &ds.queries[qi];
            const res = tree.rangeSearch(q, rq, null);
            total_range_hits += res.count;
            h = fnvMix(h, (@as(u64, res.count) << 32) ^ res.xor_hash);

            // Brute-force ground-truth verification on every 8th query
            if ((qi & 7) == 0) {
                var bf_cnt: u32 = 0;
                var bf_xor: u64 = 0;
                for (0..NUM_POINTS) |pi| {
                    if (metric.rawDist(q, &ds.points[pi]) <= rq) {
                        bf_cnt += 1;
                        bf_xor ^= (@as(u64, pi) + 1) *% 0x9e3779b97f4a7c15;
                    }
                }
                if (bf_cnt != res.count or bf_xor != res.xor_hash) {
                    range_mismatches += 1;
                }
            }
        }
    }

    // 2. Best-First k-NN Queries + exact brute-force verification
    var knn_out: [TOP_K]mtree.KnnItem = undefined;
    var bf_all = try alloc.alloc(mtree.KnnItem, NUM_POINTS);

    for (0..NUM_QUERIES) |qi| {
        const q = &ds.queries[qi];
        const got_n = try tree.knnSearch(alloc, q, TOP_K, &knn_out);
        for (0..got_n) |k| {
            h = fnvMix(h, knn_out[k].obj_id);
        }

        if ((qi & 7) == 0) {
            for (0..NUM_POINTS) |pi| {
                bf_all[pi] = .{
                    .obj_id = @as(u32, @intCast(pi)),
                    .dist = metric.rawDist(q, &ds.points[pi]),
                };
            }
            std.sort.insertion(mtree.KnnItem, bf_all, {}, mtree.KnnItem.ascOrder);
            for (0..TOP_K) |k| {
                if (knn_out[k].obj_id != bf_all[k].obj_id) {
                    knn_mismatches += 1;
                }
            }
        }
    }

    h = fnvMix(h, total_range_hits);
    h = fnvMix(h, metric.g_dist_evals);
    h = fnvMix(h, metric.g_triangle_pruned);
    h = fnvMix(h, range_mismatches);
    h = fnvMix(h, knn_mismatches);

    return h ^ ((range_mismatches + knn_mismatches) << 56);
}
