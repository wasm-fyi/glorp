const std = @import("std");

pub const LinkageStep = struct {
    left: u32,
    right: u32,
    ward_sse_delta: f64,
    merged_size: u32,
};

const MergeCandidate = struct {
    dist: f64,
    a: u16,
    b: u16,
    gen_a: u32,
    gen_b: u32,
};

fn cmpCandidate(_: void, x: MergeCandidate, y: MergeCandidate) std.math.Order {
    const ord = std.math.order(x.dist, y.dist);
    if (ord != .eq) return ord;
    if (x.a != y.a) return std.math.order(x.a, y.a);
    return std.math.order(x.b, y.b);
}

const MinHeap = std.PriorityQueue(MergeCandidate, void, cmpCandidate);

pub const UnionFind = struct {
    parent: []u32,

    pub fn init(alloc: std.mem.Allocator, n: usize) !UnionFind {
        const p = try alloc.alloc(u32, n);
        for (0..n) |i| {
            p[i] = @intCast(i);
        }
        return .{ .parent = p };
    }

    pub fn find(self: *UnionFind, x_in: u32) u32 {
        var x = x_in;
        while (self.parent[x] != x) {
            self.parent[x] = self.parent[self.parent[x]];
            x = self.parent[x];
        }
        return x;
    }

    pub fn unite(self: *UnionFind, a_in: u32, b_in: u32) u32 {
        const ra = self.find(a_in);
        const rb = self.find(b_in);
        if (ra == rb) return ra;
        if (ra < rb) {
            self.parent[rb] = ra;
            return ra;
        }
        self.parent[ra] = rb;
        return rb;
    }
};

pub fn squaredEuclidean(a: []const f64, b: []const f64) f64 {
    var s: f64 = 0.0;
    for (a, b) |va, vb| {
        const d = va - vb;
        s += d * d;
    }
    return s;
}

pub fn totalDatasetSSE(points: []const f64, n: usize, dim: usize, alloc: std.mem.Allocator) !f64 {
    const mean = try alloc.alloc(f64, dim);
    @memset(mean, 0.0);
    for (0..n) |i| {
        for (0..dim) |d| {
            mean[d] += points[i * dim + d];
        }
    }
    const inv_n = 1.0 / @as(f64, @floatFromInt(n));
    for (0..dim) |d| {
        mean[d] *= inv_n;
    }
    var sse: f64 = 0.0;
    for (0..n) |i| {
        sse += squaredEuclidean(points[i * dim .. (i + 1) * dim], mean);
    }
    return sse;
}

/// Runs Lance-Williams Ward agglomerative clustering using a min-heap of active pair
/// distances with generation-stamped lazy deletion and a Union-Find cluster tracker.
pub fn runWardClustering(
    alloc: std.mem.Allocator,
    points: []const f64,
    n: usize,
    dim: usize,
) ![]LinkageStep {
    const linkage = try alloc.alloc(LinkageStep, n - 1);
    const dist = try alloc.alloc(f64, n * n);
    const active = try alloc.alloc(bool, n);
    const sizes = try alloc.alloc(u32, n);
    const node_ids = try alloc.alloc(u32, n);
    const gens = try alloc.alloc(u32, n);
    var uf = try UnionFind.init(alloc, n);

    for (0..n) |i| {
        active[i] = true;
        sizes[i] = 1;
        node_ids[i] = @intCast(i);
        gens[i] = 0;
    }

    var pq = MinHeap.empty;
    try pq.ensureTotalCapacity(alloc, (n * (n - 1)) / 2 + n * 4);

    // Initialize pairwise Ward distances: 0.5 * ||x_i - x_j||^2 for singletons
    for (0..n) |i| {
        dist[i * n + i] = 0.0;
        const pi = points[i * dim .. (i + 1) * dim];
        for ((i + 1)..n) |j| {
            const pj = points[j * dim .. (j + 1) * dim];
            const d_ij = 0.5 * squaredEuclidean(pi, pj);
            dist[i * n + j] = d_ij;
            dist[j * n + i] = d_ij;
            try pq.push(alloc, .{
                .dist = d_ij,
                .a = @intCast(i),
                .b = @intCast(j),
                .gen_a = 0,
                .gen_b = 0,
            });
        }
    }

    var step: usize = 0;
    while (step < n - 1) {
        const cand = pq.pop() orelse return error.HeapExhausted;
        const ra = uf.find(cand.a);
        const rb = uf.find(cand.b);
        if (ra == rb) continue;
        if (!active[ra] or !active[rb]) continue;
        if (gens[ra] != cand.gen_a or gens[rb] != cand.gen_b) continue;

        const left_id = node_ids[ra];
        const right_id = node_ids[rb];
        const na = sizes[ra];
        const nb = sizes[rb];
        const d_ab = dist[ra * n + rb];

        const merged_root = uf.unite(ra, rb);
        const retired_root = if (merged_root == ra) rb else ra;
        active[retired_root] = false;

        const new_size = na + nb;
        sizes[merged_root] = new_size;
        gens[merged_root] += 1;
        node_ids[merged_root] = @intCast(n + step);

        linkage[step] = .{
            .left = @min(left_id, right_id),
            .right = @max(left_id, right_id),
            .ward_sse_delta = d_ab,
            .merged_size = new_size,
        };
        step += 1;

        if (step == n - 1) break;

        // Lance-Williams update for Ward linkage across all remaining active clusters k
        const na_f: f64 = @floatFromInt(na);
        const nb_f: f64 = @floatFromInt(nb);
        const nab_f: f64 = @floatFromInt(new_size);
        const g_new = gens[merged_root];

        for (0..n) |k| {
            if (!active[k] or k == merged_root) continue;
            const nk_f: f64 = @floatFromInt(sizes[k]);
            const d_ak = dist[ra * n + k];
            const d_bk = dist[rb * n + k];
            const denom = nab_f + nk_f;
            const d_new = ((na_f + nk_f) * d_ak + (nb_f + nk_f) * d_bk - nk_f * d_ab) / denom;
            const clamped = if (d_new < 0.0) 0.0 else d_new;

            dist[merged_root * n + k] = clamped;
            dist[k * n + merged_root] = clamped;

            const lo: u16 = @intCast(@min(merged_root, k));
            const hi: u16 = @intCast(@max(merged_root, k));
            const gen_lo = if (lo == merged_root) g_new else gens[k];
            const gen_hi = if (hi == merged_root) g_new else gens[k];
            try pq.push(alloc, .{
                .dist = clamped,
                .a = lo,
                .b = hi,
                .gen_a = gen_lo,
                .gen_b = gen_hi,
            });
        }
    }

    return linkage;
}

/// Cuts a dendrogram into k clusters and returns flat cluster labels [0..k-1] plus within-cluster SSE.
pub fn cutDendrogram(
    alloc: std.mem.Allocator,
    points: []const f64,
    linkage: []const LinkageStep,
    n: usize,
    dim: usize,
    k: usize,
) !struct { labels: []u32, within_sse: f64 } {
    var uf = try UnionFind.init(alloc, n);
    // Track representative point index for each dendrogram node ID
    const node_rep = try alloc.alloc(u32, n + linkage.len);
    for (0..n) |i| {
        node_rep[i] = @intCast(i);
    }

    const merges_to_apply = n - k;
    for (0..merges_to_apply) |s| {
        const l = linkage[s];
        const rep_a = node_rep[l.left];
        const rep_b = node_rep[l.right];
        node_rep[n + s] = uf.unite(rep_a, rep_b);
    }

    const labels = try alloc.alloc(u32, n);
    const root_to_label = try alloc.alloc(i32, n);
    @memset(root_to_label, -1);

    const centroids = try alloc.alloc(f64, k * dim);
    @memset(centroids, 0.0);
    const counts = try alloc.alloc(u32, k);
    @memset(counts, 0);

    var next_label: u32 = 0;
    for (0..n) |i| {
        const root = uf.find(@intCast(i));
        if (root_to_label[root] < 0) {
            root_to_label[root] = @intCast(next_label);
            next_label += 1;
        }
        const lbl: u32 = @intCast(root_to_label[root]);
        labels[i] = lbl;
        counts[lbl] += 1;
        for (0..dim) |d| {
            centroids[lbl * dim + d] += points[i * dim + d];
        }
    }

    for (0..k) |c| {
        if (counts[c] > 0) {
            const inv = 1.0 / @as(f64, @floatFromInt(counts[c]));
            for (0..dim) |d| {
                centroids[c * dim + d] *= inv;
            }
        }
    }

    var within_sse: f64 = 0.0;
    for (0..n) |i| {
        const lbl = labels[i];
        within_sse += squaredEuclidean(
            points[i * dim .. (i + 1) * dim],
            centroids[lbl * dim .. (lbl + 1) * dim],
        );
    }

    return .{ .labels = labels, .within_sse = within_sse };
}
