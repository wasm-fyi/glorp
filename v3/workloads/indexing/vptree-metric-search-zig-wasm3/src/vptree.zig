const std = @import("std");

pub const DIM: usize = 32;
pub const LEAF_CAP: usize = 16;
const Vec4f = @Vector(4, f32);

pub const Metric = enum {
    l2_euclidean,
    cosine_chord,
    l1_manhattan,
};

pub const Point = struct {
    coords: [DIM]f32 align(16),
};

pub const Neighbor = struct {
    dist: f32,
    id: u32,
};

fn maxHeapCmp(_: void, a: Neighbor, b: Neighbor) std.math.Order {
    // Max-heap: largest distance pops first so root == k-th closest distance tau.
    if (a.dist > b.dist) return .lt;
    if (a.dist < b.dist) return .gt;
    if (a.id > b.id) return .lt;
    if (a.id < b.id) return .gt;
    return .eq;
}

pub fn ascNeighborLess(_: void, a: Neighbor, b: Neighbor) bool {
    if (a.dist != b.dist) return a.dist < b.dist;
    return a.id < b.id;
}

pub fn metricDistance(a: *const Point, b: *const Point, metric: Metric) f32 {
    switch (metric) {
        .l2_euclidean => {
            var acc: Vec4f = @splat(0.0);
            comptime var k: usize = 0;
            inline while (k < DIM) : (k += 4) {
                const va: Vec4f = a.coords[k..][0..4].*;
                const vb: Vec4f = b.coords[k..][0..4].*;
                const d = va - vb;
                acc += d * d;
            }
            const sum = @reduce(.Add, acc);
            return @sqrt(sum);
        },
        .cosine_chord => {
            // Chord distance sqrt(2 * (1 - cos(a,b))) for unit-normalized vectors,
            // computed via SIMD128 dot + norm products for arbitrary vectors (exact metric).
            var dot_v: Vec4f = @splat(0.0);
            var na_v: Vec4f = @splat(0.0);
            var nb_v: Vec4f = @splat(0.0);
            comptime var k: usize = 0;
            inline while (k < DIM) : (k += 4) {
                const va: Vec4f = a.coords[k..][0..4].*;
                const vb: Vec4f = b.coords[k..][0..4].*;
                dot_v += va * vb;
                na_v += va * va;
                nb_v += vb * vb;
            }
            const dot = @reduce(.Add, dot_v);
            const denom = @sqrt(@reduce(.Add, na_v) * @reduce(.Add, nb_v));
            if (denom <= 1e-12) return 0.0;
            const cos_sim = std.math.clamp(dot / denom, @as(f32, -1.0), @as(f32, 1.0));
            return @sqrt(@max(@as(f32, 0.0), 2.0 * (1.0 - cos_sim)));
        },
        .l1_manhattan => {
            var acc: Vec4f = @splat(0.0);
            comptime var k: usize = 0;
            inline while (k < DIM) : (k += 4) {
                const va: Vec4f = a.coords[k..][0..4].*;
                const vb: Vec4f = b.coords[k..][0..4].*;
                acc += @abs(va - vb);
            }
            return @reduce(.Add, acc);
        },
    }
}

pub const VPNode = struct {
    vp_id: u32,
    mu: f32,
    left: i32,
    right: i32,
    start: u32,
    count: u32,
};

const ItemDist = struct {
    id: u32,
    dist: f32,
};

pub const VPTree = struct {
    points: []const Point,
    metric: Metric,
    nodes: std.ArrayList(VPNode),
    items: []ItemDist,
    dist_evals: u64,

    pub fn build(allocator: std.mem.Allocator, points: []const Point, metric: Metric) !VPTree {
        const n = points.len;
        const items = try allocator.alloc(ItemDist, n);
        for (0..n) |i| {
            items[i] = .{ .id = @intCast(i), .dist = 0.0 };
        }
        var tree = VPTree{
            .points = points,
            .metric = metric,
            .nodes = .empty,
            .items = items,
            .dist_evals = 0,
        };
        try tree.nodes.ensureTotalCapacity(allocator, (n / 4) + 16);
        _ = try tree.buildNode(allocator, 0, n);
        return tree;
    }

    fn selectVantagePoint(self: *const VPTree, start: usize, end: usize) usize {
        const len = end - start;
        if (len <= 4) return start;
        const step = @max(@as(usize, 1), len / 6);
        var best_idx = start;
        var best_spread: f32 = -1.0;

        var cand = start;
        var c_count: usize = 0;
        while (cand < end and c_count < 6) : ({
            cand += step;
            c_count += 1;
        }) {
            var sum: f32 = 0.0;
            var sum_sq: f32 = 0.0;
            var p_count: usize = 0;
            var p = start;
            while (p < end and p_count < 8) : ({
                p += step;
                p_count += 1;
            }) {
                const d = metricDistance(&self.points[self.items[cand].id], &self.points[self.items[p].id], self.metric);
                sum += d;
                sum_sq += d * d;
            }
            const n_f: f32 = @floatFromInt(p_count);
            const mean = sum / n_f;
            const variance = (sum_sq / n_f) - mean * mean;
            if (variance > best_spread) {
                best_spread = variance;
                best_idx = cand;
            }
        }
        return best_idx;
    }

    fn partitionNth(slice: []ItemDist, kth: usize) void {
        var lo: usize = 0;
        var hi: usize = slice.len - 1;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const pivot = slice[mid].dist;
            var i = lo;
            var j = hi;
            while (i <= j) {
                while (slice[i].dist < pivot) : (i += 1) {}
                while (slice[j].dist > pivot) : (j -= 1) {}
                if (i <= j) {
                    const tmp = slice[i];
                    slice[i] = slice[j];
                    slice[j] = tmp;
                    i += 1;
                    if (j == 0) break;
                    j -= 1;
                }
            }
            if (j < kth) lo = i;
            if (kth < i) hi = j;
        }
    }

    fn buildNode(self: *VPTree, allocator: std.mem.Allocator, start: usize, end: usize) !i32 {
        if (start >= end) return -1;
        const count = end - start;
        const node_idx: i32 = @intCast(self.nodes.items.len);

        if (count <= LEAF_CAP) {
            try self.nodes.append(allocator, .{
                .vp_id = self.items[start].id,
                .mu = 0.0,
                .left = -1,
                .right = -1,
                .start = @intCast(start),
                .count = @intCast(count),
            });
            return node_idx;
        }

        const vp_pos = self.selectVantagePoint(start, end);
        const tmp = self.items[start];
        self.items[start] = self.items[vp_pos];
        self.items[vp_pos] = tmp;

        const vp_id = self.items[start].id;
        const sub_start = start + 1;
        const sub_len = end - sub_start;
        for (sub_start..end) |i| {
            self.items[i].dist = metricDistance(&self.points[vp_id], &self.points[self.items[i].id], self.metric);
        }

        const mid_rel = sub_len / 2;
        partitionNth(self.items[sub_start..end], mid_rel);
        const mu = self.items[sub_start + mid_rel].dist;

        try self.nodes.append(allocator, .{
            .vp_id = vp_id,
            .mu = mu,
            .left = -1,
            .right = -1,
            .start = @intCast(start),
            .count = 0,
        });

        const left_idx = try self.buildNode(allocator, sub_start, sub_start + mid_rel + 1);
        const right_idx = try self.buildNode(allocator, sub_start + mid_rel + 1, end);
        self.nodes.items[@intCast(node_idx)].left = left_idx;
        self.nodes.items[@intCast(node_idx)].right = right_idx;
        return node_idx;
    }

    const MaxHeap = std.PriorityQueue(Neighbor, void, maxHeapCmp);

    fn searchNode(
        self: *VPTree,
        allocator: std.mem.Allocator,
        node_idx: i32,
        query: *const Point,
        k: usize,
        heap: *MaxHeap,
    ) !void {
        if (node_idx < 0) return;
        const node = self.nodes.items[@intCast(node_idx)];

        if (node.count > 0) {
            const s: usize = node.start;
            const e: usize = s + node.count;
            for (s..e) |i| {
                const pid = self.items[i].id;
                const d = metricDistance(query, &self.points[pid], self.metric);
                self.dist_evals += 1;
                if (heap.items.len < k) {
                    try heap.push(allocator, .{ .dist = d, .id = pid });
                } else if (d < heap.peek().?.dist) {
                    _ = heap.pop();
                    try heap.push(allocator, .{ .dist = d, .id = pid });
                }
            }
            return;
        }

        const d = metricDistance(query, &self.points[node.vp_id], self.metric);
        self.dist_evals += 1;
        if (heap.items.len < k) {
            try heap.push(allocator, .{ .dist = d, .id = node.vp_id });
        } else if (d < heap.peek().?.dist) {
            _ = heap.pop();
            try heap.push(allocator, .{ .dist = d, .id = node.vp_id });
        }

        const tau: f32 = if (heap.items.len < k) std.math.inf(f32) else heap.peek().?.dist;

        if (d < node.mu) {
            if (d - tau <= node.mu) {
                try self.searchNode(allocator, node.left, query, k, heap);
            }
            const tau2: f32 = if (heap.items.len < k) std.math.inf(f32) else heap.peek().?.dist;
            if (d + tau2 >= node.mu) {
                try self.searchNode(allocator, node.right, query, k, heap);
            }
        } else {
            if (d + tau >= node.mu) {
                try self.searchNode(allocator, node.right, query, k, heap);
            }
            const tau2: f32 = if (heap.items.len < k) std.math.inf(f32) else heap.peek().?.dist;
            if (d - tau2 <= node.mu) {
                try self.searchNode(allocator, node.left, query, k, heap);
            }
        }
    }

    pub fn knnSearch(
        self: *VPTree,
        allocator: std.mem.Allocator,
        query: *const Point,
        k: usize,
        out: []Neighbor,
    ) !usize {
        var heap = MaxHeap.initContext({});
        defer heap.deinit(allocator);
        try self.searchNode(allocator, 0, query, k, &heap);

        const found = @min(k, heap.items.len);
        var idx = found;
        while (idx > 0) {
            idx -= 1;
            out[idx] = heap.pop().?;
        }
        std.sort.pdq(Neighbor, out[0..found], {}, ascNeighborLess);
        return found;
    }
};
