const std = @import("std");
const ph = @import("pairing_heap.zig");

pub const Edge = struct {
    u: u32,
    v: u32,
    w: i64,
};

pub const AdjEdge = struct {
    to: u32,
    w: i64,
    eid: u32,
};

pub const Top2 = struct {
    max1: i64,
    max2: i64,

    pub const EMPTY: Top2 = .{ .max1 = -1, .max2 = -1 };

    pub fn combine(a: Top2, b: Top2) Top2 {
        var m1 = a.max1;
        if (b.max1 > m1) m1 = b.max1;
        var m2: i64 = -1;
        inline for (.{ a.max1, a.max2, b.max1, b.max2 }) |cand| {
            if (cand < m1 and cand > m2) m2 = cand;
        }
        return .{ .max1 = m1, .max2 = m2 };
    }
};

pub const MstResult = struct {
    mst_weight: i64,
    second_best_non_strict: i64,
    second_best_strict: i64,
    tree_edges: u32,
    meld_ops: u64,
    decrease_ops: u64,
    hld_queries: u64,
    kruskal_mst_weight: i64,
    audit_ok: bool,
};

const TreeAdj = struct {
    to: u32,
    w: i64,
};

const HldSolver = struct {
    n: usize,
    parent: []u32,
    depth: []u32,
    size: []u32,
    heavy: []u32,
    head: []u32,
    pos: []u32,
    up_weight: []i64,
    seg: []Top2,
    seg_n: usize,

    pub fn init(
        alloc: std.mem.Allocator,
        n: usize,
        tree_adj: [][]TreeAdj,
    ) !HldSolver {
        const parent = try alloc.alloc(u32, n);
        const depth = try alloc.alloc(u32, n);
        const size = try alloc.alloc(u32, n);
        const heavy = try alloc.alloc(u32, n);
        const head = try alloc.alloc(u32, n);
        const pos = try alloc.alloc(u32, n);
        const up_weight = try alloc.alloc(i64, n);

        @memset(heavy, ph.NONE);
        @memset(parent, ph.NONE);
        @memset(depth, 0);
        @memset(size, 1);
        @memset(up_weight, -1);

        // Iterative BFS/DFS order to compute subtree sizes & heavy child
        const order = try alloc.alloc(u32, n);
        var ord_len: usize = 0;
        const stack = try alloc.alloc(u32, n);
        var sp: usize = 0;
        stack[sp] = 0;
        sp += 1;
        while (sp > 0) {
            sp -= 1;
            const u = stack[sp];
            order[ord_len] = u;
            ord_len += 1;
            for (tree_adj[u]) |e| {
                if (e.to != parent[u]) {
                    parent[e.to] = u;
                    depth[e.to] = depth[u] + 1;
                    up_weight[e.to] = e.w;
                    stack[sp] = e.to;
                    sp += 1;
                }
            }
        }

        // Bottom-up size & heavy child
        var idx: usize = ord_len;
        while (idx > 0) {
            idx -= 1;
            const u = order[idx];
            var max_sub: u32 = 0;
            for (tree_adj[u]) |e| {
                if (e.to != parent[u]) {
                    size[u] += size[e.to];
                    if (size[e.to] > max_sub) {
                        max_sub = size[e.to];
                        heavy[u] = e.to;
                    }
                }
            }
        }

        // Iterative HLD decomposition using explicit chain stack
        const StackFrame = struct { u: u32, h: u32 };
        const df_stack = try alloc.alloc(StackFrame, n);
        var df_sp: usize = 0;
        df_stack[df_sp] = .{ .u = 0, .h = 0 };
        df_sp += 1;
        var cur_pos: u32 = 0;
        while (df_sp > 0) {
            df_sp -= 1;
            const fr = df_stack[df_sp];
            const u = fr.u;
            head[u] = fr.h;
            pos[u] = cur_pos;
            cur_pos += 1;

            // Push light children first so heavy child is popped first
            for (tree_adj[u]) |e| {
                if (e.to != parent[u] and e.to != heavy[u]) {
                    df_stack[df_sp] = .{ .u = e.to, .h = e.to };
                    df_sp += 1;
                }
            }
            if (heavy[u] != ph.NONE) {
                df_stack[df_sp] = .{ .u = heavy[u], .h = fr.h };
                df_sp += 1;
            }
        }

        const seg = try alloc.alloc(Top2, 2 * n);
        @memset(seg, Top2.EMPTY);
        for (0..n) |u| {
            seg[n + pos[u]] = .{ .max1 = up_weight[u], .max2 = -1 };
        }
        var i: usize = n - 1;
        while (i > 0) : (i -= 1) {
            seg[i] = Top2.combine(seg[i << 1], seg[(i << 1) | 1]);
        }

        return .{
            .n = n,
            .parent = parent,
            .depth = depth,
            .size = size,
            .heavy = heavy,
            .head = head,
            .pos = pos,
            .up_weight = up_weight,
            .seg = seg,
            .seg_n = n,
        };
    }

    fn segQuery(self: *const HldSolver, l_in: usize, r_in: usize) Top2 {
        if (l_in > r_in) return Top2.EMPTY;
        var l = l_in + self.seg_n;
        var r = r_in + self.seg_n + 1;
        var res = Top2.EMPTY;
        while (l < r) {
            if ((l & 1) != 0) {
                res = Top2.combine(res, self.seg[l]);
                l += 1;
            }
            if ((r & 1) != 0) {
                r -= 1;
                res = Top2.combine(res, self.seg[r]);
            }
            l >>= 1;
            r >>= 1;
        }
        return res;
    }

    pub fn queryPathTop2(self: *const HldSolver, u_in: u32, v_in: u32) Top2 {
        var u = u_in;
        var v = v_in;
        var res = Top2.EMPTY;
        while (self.head[u] != self.head[v]) {
            if (self.depth[self.head[u]] < self.depth[self.head[v]]) {
                const tmp = u;
                u = v;
                v = tmp;
            }
            res = Top2.combine(res, self.segQuery(self.pos[self.head[u]], self.pos[u]));
            u = self.parent[self.head[u]];
        }
        if (self.depth[u] > self.depth[v]) {
            const tmp = u;
            u = v;
            v = tmp;
        }
        if (u != v) {
            res = Top2.combine(res, self.segQuery(self.pos[u] + 1, self.pos[v]));
        }
        return res;
    }
};

fn kruskalAudit(alloc: std.mem.Allocator, n: usize, edges: []const Edge) !i64 {
    const sorted = try alloc.dupe(Edge, edges);
    std.sort.pdq(Edge, sorted, {}, struct {
        fn lt(_: void, a: Edge, b: Edge) bool {
            return a.w < b.w;
        }
    }.lt);
    const par = try alloc.alloc(u32, n);
    const rnk = try alloc.alloc(u8, n);
    for (0..n) |i| {
        par[i] = @intCast(i);
        rnk[i] = 0;
    }
    var total: i64 = 0;
    var count: usize = 0;
    for (sorted) |e| {
        var ru = e.u;
        while (par[ru] != ru) {
            par[ru] = par[par[ru]];
            ru = par[ru];
        }
        var rv = e.v;
        while (par[rv] != rv) {
            par[rv] = par[par[rv]];
            rv = par[rv];
        }
        if (ru != rv) {
            if (rnk[ru] < rnk[rv]) {
                par[ru] = rv;
            } else if (rnk[ru] > rnk[rv]) {
                par[rv] = ru;
            } else {
                par[rv] = ru;
                rnk[ru] += 1;
            }
            total += e.w;
            count += 1;
            if (count + 1 == n) break;
        }
    }
    return total;
}

pub fn solveMstAndSecondBest(
    alloc: std.mem.Allocator,
    n: usize,
    edges: []const Edge,
) !MstResult {
    // Build CSR adjacency list
    const deg = try alloc.alloc(u32, n);
    @memset(deg, 0);
    for (edges) |e| {
        deg[e.u] += 1;
        deg[e.v] += 1;
    }
    const head = try alloc.alloc(u32, n + 1);
    head[0] = 0;
    for (0..n) |i| {
        head[i + 1] = head[i] + deg[i];
    }
    const adj = try alloc.alloc(AdjEdge, edges.len * 2);
    const cur = try alloc.dupe(u32, head[0..n]);
    for (edges, 0..) |e, eid| {
        const ei: u32 = @intCast(eid);
        adj[cur[e.u]] = .{ .to = e.v, .w = e.w, .eid = ei };
        cur[e.u] += 1;
        adj[cur[e.v]] = .{ .to = e.u, .w = e.w, .eid = ei };
        cur[e.v] += 1;
    }

    // Prim's algorithm using Pairing Heap with decreaseKey
    const INF: i64 = std.math.maxInt(i64) / 4;
    const best_w = try alloc.alloc(i64, n);
    const parent_v = try alloc.alloc(u32, n);
    const parent_eid = try alloc.alloc(u32, n);
    const in_mst = try alloc.alloc(bool, n);
    const heap_id = try alloc.alloc(u32, n);
    const in_tree_edge = try alloc.alloc(bool, edges.len);

    @memset(best_w, INF);
    @memset(parent_v, ph.NONE);
    @memset(parent_eid, ph.NONE);
    @memset(in_mst, false);
    @memset(heap_id, ph.NONE);
    @memset(in_tree_edge, false);

    var heap = try ph.PairingHeap.init(alloc, n + 4);
    best_w[0] = 0;
    heap_id[0] = heap.push(0, 0);

    var mst_weight: i64 = 0;
    var tree_edges: u32 = 0;

    while (!heap.isEmpty()) {
        const item = heap.popMin();
        const u = item.vertex;
        if (in_mst[u]) continue;
        in_mst[u] = true;
        if (parent_eid[u] != ph.NONE) {
            in_tree_edge[parent_eid[u]] = true;
            mst_weight += item.key;
            tree_edges += 1;
        }
        for (adj[head[u]..head[u + 1]]) |ae| {
            const v = ae.to;
            if (!in_mst[v] and ae.w < best_w[v]) {
                best_w[v] = ae.w;
                parent_v[v] = u;
                parent_eid[v] = ae.eid;
                if (heap_id[v] == ph.NONE) {
                    heap_id[v] = heap.push(v, ae.w);
                } else {
                    heap.decreaseKey(heap_id[v], ae.w);
                }
            }
        }
    }

    // Build MST adjacency for HLD
    const tdeg = try alloc.alloc(u32, n);
    @memset(tdeg, 0);
    for (edges, 0..) |e, eid| {
        if (in_tree_edge[eid]) {
            tdeg[e.u] += 1;
            tdeg[e.v] += 1;
        }
    }
    const tree_adj = try alloc.alloc([]TreeAdj, n);
    for (0..n) |i| {
        tree_adj[i] = try alloc.alloc(TreeAdj, tdeg[i]);
    }
    const tcur = try alloc.alloc(u32, n);
    @memset(tcur, 0);
    for (edges, 0..) |e, eid| {
        if (in_tree_edge[eid]) {
            tree_adj[e.u][tcur[e.u]] = .{ .to = e.v, .w = e.w };
            tcur[e.u] += 1;
            tree_adj[e.v][tcur[e.v]] = .{ .to = e.u, .w = e.w };
            tcur[e.v] += 1;
        }
    }

    const hld = try HldSolver.init(alloc, n, tree_adj);

    var second_non_strict: i64 = INF;
    var second_strict: i64 = INF;
    var hld_queries: u64 = 0;

    for (edges, 0..) |e, eid| {
        if (in_tree_edge[eid]) continue;
        hld_queries += 1;
        const t2 = hld.queryPathTop2(e.u, e.v);
        if (t2.max1 >= 0) {
            const cand1 = mst_weight - t2.max1 + e.w;
            if (cand1 < second_non_strict) second_non_strict = cand1;
            if (cand1 > mst_weight and cand1 < second_strict) {
                second_strict = cand1;
            } else if (t2.max2 >= 0) {
                const cand2 = mst_weight - t2.max2 + e.w;
                if (cand2 > mst_weight and cand2 < second_strict) {
                    second_strict = cand2;
                }
            }
        }
    }

    const kruskal_w = try kruskalAudit(alloc, n, edges);
    var audit_ok = (kruskal_w == mst_weight) and (tree_edges + 1 == n);

    // Direct O(N) path-max audit on smaller instances to verify HLD Top2 queries
    if (n <= 96 and audit_ok) {
        var brute_strict: i64 = INF;
        for (edges, 0..) |e, eid| {
            if (in_tree_edge[eid]) continue;
            var a = e.u;
            var b = e.v;
            var m1: i64 = -1;
            var m2: i64 = -1;
            while (a != b) {
                if (hld.depth[a] < hld.depth[b]) {
                    const tmp = a;
                    a = b;
                    b = tmp;
                }
                const w = hld.up_weight[a];
                if (w > m1) {
                    m2 = m1;
                    m1 = w;
                } else if (w < m1 and w > m2) {
                    m2 = w;
                }
                a = hld.parent[a];
            }
            if (m1 >= 0) {
                const c1 = mst_weight - m1 + e.w;
                if (c1 > mst_weight and c1 < brute_strict) {
                    brute_strict = c1;
                } else if (m2 >= 0) {
                    const c2 = mst_weight - m2 + e.w;
                    if (c2 > mst_weight and c2 < brute_strict) brute_strict = c2;
                }
            }
        }
        if (brute_strict != second_strict) audit_ok = false;
    }

    return .{
        .mst_weight = mst_weight,
        .second_best_non_strict = second_non_strict,
        .second_best_strict = second_strict,
        .tree_edges = tree_edges,
        .meld_ops = heap.meld_ops,
        .decrease_ops = heap.decrease_ops,
        .hld_queries = hld_queries,
        .kruskal_mst_weight = kruskal_w,
        .audit_ok = audit_ok,
    };
}
