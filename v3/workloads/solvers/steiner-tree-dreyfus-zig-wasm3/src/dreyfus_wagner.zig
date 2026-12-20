const std = @import("std");
const graph = @import("graph.zig");

const Graph = graph.Graph;
const ShortestPaths = graph.ShortestPaths;
const Edge = graph.Edge;
const INF_W = graph.INF_W;

const BackKind = enum(u8) {
    none = 0,
    leaf = 1,
    merge = 2,
    extend = 3,
};

const BackPtr = struct {
    kind: BackKind,
    val: u16, // terminal idx for leaf, submask for merge, vertex u for extend
};

pub const SteinerResult = struct {
    opt_weight: u64,
    tree_edges: []Edge,
    steiner_nodes: u32,
    dp_states_eval: u64,
};

fn reconstructDp(
    n: usize,
    terminals: []const u16,
    sp: ShortestPaths,
    g: Graph,
    dp_bp: []const BackPtr,
    g_bp: []const BackPtr,
    mask: usize,
    v: usize,
    collected: *std.ArrayList(Edge),
    alloc: std.mem.Allocator,
) !void {
    const bp = dp_bp[mask * n + v];
    switch (bp.kind) {
        .leaf => {
            const t_node: usize = terminals[bp.val];
            try sp.tracePathEdges(g, t_node, v, collected, alloc);
        },
        .extend => {
            const u: usize = bp.val;
            if (u != v) {
                try sp.tracePathEdges(g, u, v, collected, alloc);
            }
            const g_entry = g_bp[mask * n + u];
            if (g_entry.kind == .merge) {
                const sub: usize = g_entry.val;
                const rem: usize = mask ^ sub;
                try reconstructDp(n, terminals, sp, g, dp_bp, g_bp, sub, u, collected, alloc);
                try reconstructDp(n, terminals, sp, g, dp_bp, g_bp, rem, u, collected, alloc);
            }
        },
        .merge, .none => {},
    }
}

fn lessEdge(_: void, a: Edge, b: Edge) bool {
    if (a.w != b.w) return a.w < b.w;
    if (a.u != b.u) return a.u < b.u;
    return a.v < b.v;
}

fn findRoot(parent: []u16, x_in: u16) u16 {
    var x = x_in;
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

pub fn solveDreyfusWagner(
    alloc: std.mem.Allocator,
    g: Graph,
    terminals: []const u16,
) !SteinerResult {
    const n = g.n;
    const k = terminals.len;
    const num_masks: usize = @as(usize, 1) << @intCast(k);

    const sp = try ShortestPaths.compute(alloc, g);

    const dp = try alloc.alloc(u32, num_masks * n);
    @memset(dp, INF_W);

    const g_val = try alloc.alloc(u32, num_masks * n);
    @memset(g_val, INF_W);

    const dp_bp = try alloc.alloc(BackPtr, num_masks * n);
    @memset(dp_bp, BackPtr{ .kind = .none, .val = 0 });

    const g_bp = try alloc.alloc(BackPtr, num_masks * n);
    @memset(g_bp, BackPtr{ .kind = .none, .val = 0 });

    // Base cases: single-terminal masks
    for (0..k) |i| {
        const mask = @as(usize, 1) << @intCast(i);
        const t = terminals[i];
        for (0..n) |v| {
            dp[mask * n + v] = sp.getDist(t, v);
            dp_bp[mask * n + v] = BackPtr{ .kind = .leaf, .val = @intCast(i) };
        }
    }

    var states_eval: u64 = 0;

    // Order masks by popcount ascending so all proper submasks are already finalized
    var pop_buckets = try alloc.alloc(std.ArrayList(u16), k + 1);
    for (0..k + 1) |b| {
        pop_buckets[b] = .empty;
    }
    for (1..num_masks) |m| {
        const pc = @popCount(m);
        try pop_buckets[pc].append(alloc, @intCast(m));
    }

    for (2..k + 1) |sz| {
        for (pop_buckets[sz].items) |m_u16| {
            const mask: usize = m_u16;
            const mask_off = mask * n;

            // Step 1: g[mask][v] = min_{sub proper non-empty} (dp[sub][v] + dp[mask^sub][v])
            var sub = (mask - 1) & mask;
            while (sub > 0) : (sub = (sub - 1) & mask) {
                const rem = mask ^ sub;
                if (sub < rem) {
                    const sub_off = sub * n;
                    const rem_off = rem * n;
                    for (0..n) |v| {
                        const a = dp[sub_off + v];
                        const b = dp[rem_off + v];
                        if (a < INF_W and b < INF_W) {
                            const sum = a + b;
                            if (sum < g_val[mask_off + v]) {
                                g_val[mask_off + v] = sum;
                                g_bp[mask_off + v] = BackPtr{ .kind = .merge, .val = @intCast(sub) };
                            }
                        }
                        states_eval += 1;
                    }
                }
            }

            // Step 2: dp[mask][v] = min_{u in V} (g[mask][u] + dist[u][v])
            for (0..n) |u| {
                const gu = g_val[mask_off + u];
                if (gu >= INF_W) continue;
                const dist_u_off = u * n;
                for (0..n) |v| {
                    const d = sp.dist[dist_u_off + v];
                    if (d >= INF_W) continue;
                    const cand = gu + d;
                    if (cand < dp[mask_off + v]) {
                        dp[mask_off + v] = cand;
                        dp_bp[mask_off + v] = BackPtr{ .kind = .extend, .val = @intCast(u) };
                    }
                }
            }
        }
    }

    const full_mask = num_masks - 1;
    const root_t: usize = terminals[0];
    const opt_weight = dp[full_mask * n + root_t];

    // Reconstruct raw shortest-path edge multiset, then prune cycles/redundant branches to exact Steiner tree
    var raw_edges: std.ArrayList(Edge) = .empty;
    try reconstructDp(n, terminals, sp, g, dp_bp, g_bp, full_mask, root_t, &raw_edges, alloc);

    std.sort.pdq(Edge, raw_edges.items, {}, lessEdge);

    // Deduplicate and take Kruskal MST on reconstructed edge set to guarantee tree structure
    const parent = try alloc.alloc(u16, n);
    for (0..n) |i| parent[i] = @intCast(i);

    var tree_edges: std.ArrayList(Edge) = .empty;
    var is_term = try alloc.alloc(bool, n);
    @memset(is_term, false);
    for (terminals) |t| is_term[t] = true;

    for (raw_edges.items) |e| {
        const ru = findRoot(parent, e.u);
        const rv = findRoot(parent, e.v);
        if (ru != rv) {
            parent[ru] = rv;
            try tree_edges.append(alloc, e);
        }
    }

    // Prune any non-terminal leaves if shortest-path overlaps created Steiner dead-ends
    var deg = try alloc.alloc(u16, n);
    var alive = try alloc.alloc(bool, tree_edges.items.len);
    @memset(alive, true);

    var changed = true;
    while (changed) {
        changed = false;
        @memset(deg, 0);
        for (tree_edges.items, 0..) |e, idx| {
            if (!alive[idx]) continue;
            deg[e.u] += 1;
            deg[e.v] += 1;
        }
        for (tree_edges.items, 0..) |e, idx| {
            if (!alive[idx]) continue;
            if ((deg[e.u] == 1 and !is_term[e.u]) or (deg[e.v] == 1 and !is_term[e.v])) {
                alive[idx] = false;
                changed = true;
            }
        }
    }

    var final_edges: std.ArrayList(Edge) = .empty;
    var used_vertex = try alloc.alloc(bool, n);
    @memset(used_vertex, false);
    for (tree_edges.items, 0..) |e, idx| {
        if (!alive[idx]) continue;
        try final_edges.append(alloc, e);
        used_vertex[e.u] = true;
        used_vertex[e.v] = true;
    }

    var steiner_cnt: u32 = 0;
    for (0..n) |v| {
        if (used_vertex[v] and !is_term[v]) {
            steiner_cnt += 1;
        }
    }

    return SteinerResult{
        .opt_weight = opt_weight,
        .tree_edges = final_edges.items,
        .steiner_nodes = steiner_cnt,
        .dp_states_eval = states_eval,
    };
}
