const std = @import("std");

pub const WeightedEdge = struct {
    u: u32,
    v: u32,
    w: u32,
    id: u32,
};

pub const Dsu = struct {
    parent: []u32,
    rank: []u8,
    components: u32,

    pub fn init(alloc: std.mem.Allocator, n: u32) !Dsu {
        const parent = try alloc.alloc(u32, n);
        const rank = try alloc.alloc(u8, n);
        for (0..n) |i| {
            parent[i] = @intCast(i);
            rank[i] = 0;
        }
        return .{
            .parent = parent,
            .rank = rank,
            .components = n,
        };
    }

    pub fn find(self: *Dsu, x: u32) u32 {
        const p = self.parent[x];
        if (p == x) return x;
        const gp = self.parent[p];
        if (gp == p) return p;
        self.parent[x] = gp;
        return @call(.always_tail, find, .{ self, gp });
    }

    pub fn unite(self: *Dsu, a: u32, b: u32) bool {
        var ra = self.find(a);
        var rb = self.find(b);
        if (ra == rb) return false;
        if (self.rank[ra] < self.rank[rb]) {
            const tmp = ra;
            ra = rb;
            rb = tmp;
        }
        self.parent[rb] = ra;
        if (self.rank[ra] == self.rank[rb]) {
            self.rank[ra] += 1;
        }
        self.components -= 1;
        return true;
    }
};

pub fn radixSortEdges(alloc: std.mem.Allocator, edges: []WeightedEdge) !void {
    if (edges.len <= 1) return;
    const scratch = try alloc.alloc(WeightedEdge, edges.len);
    var src = edges;
    var dst = scratch;

    var counts: [256]u32 = undefined;
    inline for (0..4) |pass| {
        @memset(&counts, 0);
        const shift: u5 = @intCast(pass * 8);
        for (src) |e| {
            const bucket = (e.w >> shift) & 0xFF;
            counts[bucket] += 1;
        }
        var offset: u32 = 0;
        for (&counts) |*c| {
            const cnt = c.*;
            c.* = offset;
            offset += cnt;
        }
        for (src) |e| {
            const bucket = (e.w >> shift) & 0xFF;
            const pos = counts[bucket];
            dst[pos] = e;
            counts[bucket] = pos + 1;
        }
        const tmp = src;
        src = dst;
        dst = tmp;
    }
    // 4 passes -> src is back to edges
}

pub const MstReport = struct {
    total_weight: u64,
    tree_edges: u32,
    components: u32,
    bottleneck_sum: u64,
    mst_hash: u64,
};

const TreeAdj = struct {
    head: []u32,
    to: []u32,
    weight: []u32,
};

const LOG_N = 12;

fn queryBottleneck(
    u_in: u32,
    v_in: u32,
    depth: []const u32,
    up: []const [LOG_N]u32,
    max_w: []const [LOG_N]u32,
) u32 {
    var u = u_in;
    var v = v_in;
    var ans: u32 = 0;
    if (depth[u] < depth[v]) {
        const tmp = u;
        u = v;
        v = tmp;
    }
    var diff = depth[u] - depth[v];
    var k: usize = 0;
    while (diff > 0) : (k += 1) {
        if ((diff & 1) != 0) {
            if (max_w[u][k] > ans) ans = max_w[u][k];
            u = up[u][k];
        }
        diff >>= 1;
    }
    if (u == v) return ans;
    var j: usize = LOG_N;
    while (j > 0) {
        j -= 1;
        if (up[u][j] != up[v][j]) {
            if (max_w[u][j] > ans) ans = max_w[u][j];
            if (max_w[v][j] > ans) ans = max_w[v][j];
            u = up[u][j];
            v = up[v][j];
        }
    }
    if (max_w[u][0] > ans) ans = max_w[u][0];
    if (max_w[v][0] > ans) ans = max_w[v][0];
    return ans;
}

fn simdMixEdges(edges: []const WeightedEdge) u64 {
    const Vec4 = @Vector(4, u32);
    var acc: Vec4 = .{ 0x243f6a88, 0x85a308d3, 0x13198a2e, 0x03707344 };
    const mul: Vec4 = .{ 0x9e3779b1, 0x85ebca77, 0xc2b2ae3d, 0x27d4eb2f };
    var i: usize = 0;
    while (i + 4 <= edges.len) : (i += 4) {
        const vw: Vec4 = .{ edges[i].w, edges[i + 1].w, edges[i + 2].w, edges[i + 3].w };
        const vid: Vec4 = .{ edges[i].id, edges[i + 1].id, edges[i + 2].id, edges[i + 3].id };
        acc = (acc ^ vw ^ (vid << @as(@Vector(4, u5), .{ 1, 5, 9, 13 }))) *% mul;
    }
    var h: u64 = (@as(u64, acc[0]) << 32) | acc[1];
    h ^= (@as(u64, acc[2]) << 21) ^ acc[3];
    while (i < edges.len) : (i += 1) {
        h ^= (@as(u64, edges[i].w) << 32) | edges[i].id;
        h = std.math.rotl(u64, h, 11) *% 0xbf58476d1ce4e5b9;
    }
    return h;
}

pub fn solveAndVerify(alloc: std.mem.Allocator, n: u32, raw_edges: []const WeightedEdge, cross_check_sort: bool) !MstReport {
    const edges = try alloc.alloc(WeightedEdge, raw_edges.len);
    @memcpy(edges, raw_edges);
    try radixSortEdges(alloc, edges);

    if (cross_check_sort) {
        const ref_edges = try alloc.alloc(WeightedEdge, raw_edges.len);
        @memcpy(ref_edges, raw_edges);
        std.sort.pdq(WeightedEdge, ref_edges, {}, struct {
            fn lt(_: void, a: WeightedEdge, b: WeightedEdge) bool {
                if (a.w != b.w) return a.w < b.w;
                return a.id < b.id;
            }
        }.lt);
        for (edges, ref_edges) |a, b| {
            if (a.w != b.w) return error.RadixSortMismatch;
        }
    }

    var dsu = try Dsu.init(alloc, n);
    const chosen = try alloc.alloc(WeightedEdge, n);
    const is_tree = try alloc.alloc(bool, edges.len);
    @memset(is_tree, false);

    var tree_cnt: u32 = 0;
    var total_weight: u64 = 0;

    for (edges, 0..) |e, idx| {
        if (dsu.unite(e.u, e.v)) {
            chosen[tree_cnt] = e;
            is_tree[idx] = true;
            tree_cnt += 1;
            total_weight += e.w;
        }
    }

    if (tree_cnt + dsu.components != n) {
        return error.ForestCardinalityMismatch;
    }

    // Build MST CSR adjacency for bottleneck LCA verification
    const deg = try alloc.alloc(u32, n);
    @memset(deg, 0);
    for (chosen[0..tree_cnt]) |e| {
        deg[e.u] += 1;
        deg[e.v] += 1;
    }
    const head = try alloc.alloc(u32, n + 1);
    var sum: u32 = 0;
    for (0..n) |i| {
        head[i] = sum;
        sum += deg[i];
    }
    head[n] = sum;
    const to = try alloc.alloc(u32, sum);
    const ew = try alloc.alloc(u32, sum);
    const cursor = try alloc.alloc(u32, n);
    @memcpy(cursor, head[0..n]);
    for (chosen[0..tree_cnt]) |e| {
        to[cursor[e.u]] = e.v;
        ew[cursor[e.u]] = e.w;
        cursor[e.u] += 1;
        to[cursor[e.v]] = e.u;
        ew[cursor[e.v]] = e.w;
        cursor[e.v] += 1;
    }

    const depth = try alloc.alloc(u32, n);
    const visited = try alloc.alloc(bool, n);
    @memset(visited, false);
    const up = try alloc.alloc([LOG_N]u32, n);
    const max_w = try alloc.alloc([LOG_N]u32, n);
    const queue = try alloc.alloc(u32, n);

    for (0..n) |root_i| {
        if (visited[root_i]) continue;
        const root: u32 = @intCast(root_i);
        var qh: usize = 0;
        var qt: usize = 0;
        visited[root] = true;
        depth[root] = 0;
        for (0..LOG_N) |k| {
            up[root][k] = root;
            max_w[root][k] = 0;
        }
        queue[qt] = root;
        qt += 1;
        while (qh < qt) {
            const u = queue[qh];
            qh += 1;
            for (head[u]..head[u + 1]) |ei| {
                const v = to[ei];
                if (!visited[v]) {
                    visited[v] = true;
                    depth[v] = depth[u] + 1;
                    up[v][0] = u;
                    max_w[v][0] = ew[ei];
                    for (1..LOG_N) |k| {
                        const mid = up[v][k - 1];
                        up[v][k] = up[mid][k - 1];
                        max_w[v][k] = @max(max_w[v][k - 1], max_w[mid][k - 1]);
                    }
                    queue[qt] = v;
                    qt += 1;
                }
            }
        }
    }

    // Verify cycle property on all non-tree edges via bottleneck LCA queries
    var bottleneck_sum: u64 = 0;
    for (edges, 0..) |e, idx| {
        if (is_tree[idx]) continue;
        if (dsu.find(e.u) != dsu.find(e.v)) {
            return error.DisconnectedNonTreeEdge;
        }
        const bmax = queryBottleneck(e.u, e.v, depth, up, max_w);
        if (bmax > e.w) {
            return error.CyclePropertyViolated;
        }
        bottleneck_sum +%= bmax;
    }

    const mst_hash = simdMixEdges(chosen[0..tree_cnt]);
    return .{
        .total_weight = total_weight,
        .tree_edges = tree_cnt,
        .components = dsu.components,
        .bottleneck_sum = bottleneck_sum,
        .mst_hash = mst_hash,
    };
}
