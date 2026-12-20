const std = @import("std");
const vec = @import("vectors.zig");

/// Entry in an NN-Descent neighbor pool tracking whether it has been expanded in a local join.
pub const PoolEntry = struct {
    id: u32,
    dist: f32,
    is_new: bool,
};

pub const KnnGraph = struct {
    n: usize,
    k: usize,
    neighbors: []u32, // flat [n * k] sorted ascending by distance
    dists: []f32, // flat [n * k]
    total_updates: u32,
    dist_evals: u64,

    pub inline fn rowNeighbors(self: *const KnnGraph, u: usize) []const u32 {
        return self.neighbors[u * self.k ..][0..self.k];
    }
};

/// Insert (id, dist) into a sorted bounded neighbor pool of capacity k.
/// Returns true if the pool improved (new neighbor admitted).
fn poolInsert(pool: []PoolEntry, len: *usize, k: usize, id: u32, dist: f32) bool {
    const cur_len = len.*;
    if (cur_len == k and dist >= pool[k - 1].dist) {
        return false;
    }

    // Deduplicate check
    for (0..cur_len) |i| {
        if (pool[i].id == id) return false;
    }

    // Binary search insertion position
    var lo: usize = 0;
    var hi: usize = cur_len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        if (pool[mid].dist < dist or (pool[mid].dist == dist and pool[mid].id < id)) {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if (lo >= k) return false;

    const new_len = @min(cur_len + 1, k);
    var j = new_len - 1;
    while (j > lo) : (j -= 1) {
        pool[j] = pool[j - 1];
    }
    pool[lo] = .{ .id = id, .dist = dist, .is_new = true };
    len.* = new_len;
    return true;
}

/// Build an approximate kNN seed graph via NN-Descent (Dong et al., WWW 2011).
/// Performs iterative local joins over new/old forward & reverse neighborhood lists
/// until convergence (update rate < delta).
pub fn buildNnDescent(
    allocator: std.mem.Allocator,
    ds: *const vec.Dataset,
    k: usize,
    max_iters: usize,
    seed: u64,
) !KnnGraph {
    const n = ds.n;
    var rng = vec.Rng.init(seed);

    const pools = try allocator.alloc(PoolEntry, n * k);
    const lens = try allocator.alloc(usize, n);
    @memset(lens, 0);

    var dist_evals: u64 = 0;

    // 1. Random initial k-neighbors per vertex
    for (0..n) |u| {
        const row = pools[u * k ..][0..k];
        var attempts: usize = 0;
        while (lens[u] < k and attempts < k * 4) : (attempts += 1) {
            const v = @as(usize, @intCast(rng.nextU64() % n));
            if (v == u) continue;
            const d = vec.l2DistSq(ds.baseVec(u), ds.baseVec(v));
            dist_evals += 1;
            _ = poolInsert(row, &lens[u], k, @intCast(v), d);
        }
    }

    // Per-iteration bounded adjacency lists for new and old neighbors (forward + reverse)
    const max_join: usize = 24;
    const new_lists = try allocator.alloc(u32, n * max_join);
    const old_lists = try allocator.alloc(u32, n * max_join);
    const new_cnt = try allocator.alloc(usize, n);
    const old_cnt = try allocator.alloc(usize, n);

    var total_updates: u32 = 0;

    for (0..max_iters) |_| {
        @memset(new_cnt, 0);
        @memset(old_cnt, 0);

        // Collect forward & reverse new/old lists for local join
        for (0..n) |u| {
            const row = pools[u * k ..][0..lens[u]];
            for (row) |*ent| {
                const v: usize = ent.id;
                if (ent.is_new) {
                    if (new_cnt[u] < max_join) {
                        new_lists[u * max_join + new_cnt[u]] = ent.id;
                        new_cnt[u] += 1;
                    }
                    if (new_cnt[v] < max_join) {
                        new_lists[v * max_join + new_cnt[v]] = @intCast(u);
                        new_cnt[v] += 1;
                    }
                    ent.is_new = false;
                } else {
                    if (old_cnt[u] < max_join) {
                        old_lists[u * max_join + old_cnt[u]] = ent.id;
                        old_cnt[u] += 1;
                    }
                    if (old_cnt[v] < max_join) {
                        old_lists[v * max_join + old_cnt[v]] = @intCast(u);
                        old_cnt[v] += 1;
                    }
                }
            }
        }

        // Local join: pair every (new x new) and (new x old) around each hub u
        var iter_updates: u32 = 0;
        for (0..n) |u| {
            const nl = new_lists[u * max_join ..][0..new_cnt[u]];
            const ol = old_lists[u * max_join ..][0..old_cnt[u]];

            for (0..nl.len) |i| {
                const a: usize = nl[i];
                const va = ds.baseVec(a);

                // new x new
                var j = i + 1;
                while (j < nl.len) : (j += 1) {
                    const b: usize = nl[j];
                    if (a == b) continue;
                    const d = vec.l2DistSq(va, ds.baseVec(b));
                    dist_evals += 1;
                    if (poolInsert(pools[a * k ..][0..k], &lens[a], k, @intCast(b), d)) {
                        iter_updates += 1;
                    }
                    if (poolInsert(pools[b * k ..][0..k], &lens[b], k, @intCast(a), d)) {
                        iter_updates += 1;
                    }
                }

                // new x old
                for (ol) |b_u32| {
                    const b: usize = b_u32;
                    if (a == b) continue;
                    const d = vec.l2DistSq(va, ds.baseVec(b));
                    dist_evals += 1;
                    if (poolInsert(pools[a * k ..][0..k], &lens[a], k, @intCast(b), d)) {
                        iter_updates += 1;
                    }
                    if (poolInsert(pools[b * k ..][0..k], &lens[b], k, @intCast(a), d)) {
                        iter_updates += 1;
                    }
                }
            }
        }

        total_updates += iter_updates;
        // Early stop when fewer than 0.2% of edges changed
        if (iter_updates * 500 < n * k) break;
    }

    // Export compact flat neighbor & distance arrays
    const neighbors = try allocator.alloc(u32, n * k);
    const dists = try allocator.alloc(f32, n * k);
    for (0..n) |u| {
        for (0..k) |j| {
            const ent = pools[u * k + j];
            neighbors[u * k + j] = ent.id;
            dists[u * k + j] = ent.dist;
        }
    }

    return .{
        .n = n,
        .k = k,
        .neighbors = neighbors,
        .dists = dists,
        .total_updates = total_updates,
        .dist_evals = dist_evals,
    };
}
