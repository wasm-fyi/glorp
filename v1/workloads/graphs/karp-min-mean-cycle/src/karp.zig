const graph = @import("graph.zig");
const Graph = graph.Graph;
const Edge = graph.Edge;
const MAX_V = graph.MAX_V;
const MAX_E = graph.MAX_E;

const INF: i64 = 1_000_000_000_000_000;

pub const Ratio = struct {
    num: i64,
    den: i64,

    pub fn reduce(num_in: i64, den_in: i64) Ratio {
        var n = num_in;
        var d = den_in;
        if (d < 0) {
            n = -n;
            d = -d;
        }
        if (n == 0) return .{ .num = 0, .den = 1 };
        const an: u64 = if (n < 0) @intCast(-n) else @intCast(n);
        const ad: u64 = @intCast(d);
        const g = gcdU64(an, ad);
        return .{
            .num = @divTrunc(n, @as(i64, @intCast(g))),
            .den = @divTrunc(d, @as(i64, @intCast(g))),
        };
    }

    pub fn lessThan(a: Ratio, b: Ratio) bool {
        return @as(i128, a.num) * @as(i128, b.den) < @as(i128, b.num) * @as(i128, a.den);
    }

    pub fn greaterThan(a: Ratio, b: Ratio) bool {
        return @as(i128, a.num) * @as(i128, b.den) > @as(i128, b.num) * @as(i128, a.den);
    }
};

fn gcdU64(a_in: u64, b_in: u64) u64 {
    var a = a_in;
    var b = b_in;
    while (b != 0) {
        const t = a % b;
        a = b;
        b = t;
    }
    return if (a == 0) 1 else a;
}

pub const KarpResult = struct {
    has_cycle: bool,
    min_mean: Ratio,
    scc_count: u32,
    cyclic_sccs: u32,
    certified: bool,
};

pub const KarpWorkspace = struct {
    // Tarjan SCC state
    disc: [MAX_V]i32,
    low: [MAX_V]i32,
    on_stack: [MAX_V]bool,
    tarjan_stack: [MAX_V]u16,
    scc_id: [MAX_V]i32,
    scc_nodes: [MAX_V]u16,
    local_id: [MAX_V]u16,
    scc_edges: [MAX_E]Edge,

    // Karp DP distance matrix: dp[k * nc + v] for k in 0..nc
    dp: [(MAX_V + 1) * MAX_V]i64,
    // Bellman-Ford optimality check buffer
    bf_dist: [MAX_V]i128,
};

fn hasNegativeCycleScaled(n: usize, edges: []const Edge, scale: i64, shift: i64, bf_dist: *[MAX_V]i128) bool {
    // Checks whether edge weights w'(e) = scale * w(e) - shift admit a negative cycle.
    for (0..n) |i| {
        bf_dist[i] = 0;
    }
    var updated = false;
    for (0..n) |iter| {
        updated = false;
        for (edges) |e| {
            const w_prime = @as(i128, scale) * @as(i128, e.w) - @as(i128, shift);
            const cand = bf_dist[e.u] + w_prime;
            if (cand < bf_dist[e.v]) {
                bf_dist[e.v] = cand;
                updated = true;
                if (iter + 1 == n) return true;
            }
        }
        if (!updated) return false;
    }
    return false;
}

fn solveKarpScc(nc: usize, edges: []const Edge, ws: *KarpWorkspace) ?Ratio {
    if (nc == 0 or edges.len == 0) return null;

    const stride = nc;
    for (0..(nc + 1) * stride) |i| {
        ws.dp[i] = INF;
    }
    ws.dp[0] = 0;

    for (1..nc + 1) |k| {
        const prev_off = (k - 1) * stride;
        const curr_off = k * stride;
        for (edges) |e| {
            const du = ws.dp[prev_off + e.u];
            if (du < INF) {
                const cand = du + e.w;
                if (cand < ws.dp[curr_off + e.v]) {
                    ws.dp[curr_off + e.v] = cand;
                }
            }
        }
    }

    var best_min: ?Ratio = null;
    const last_off = nc * stride;
    for (0..nc) |v| {
        const dn = ws.dp[last_off + v];
        if (dn >= INF) continue;

        var max_v: ?Ratio = null;
        for (0..nc) |k| {
            const dk = ws.dp[k * stride + v];
            if (dk >= INF) continue;
            const r = Ratio.reduce(dn - dk, @intCast(nc - k));
            if (max_v == null or Ratio.greaterThan(r, max_v.?)) {
                max_v = r;
            }
        }
        if (max_v) |mv| {
            if (best_min == null or Ratio.lessThan(mv, best_min.?)) {
                best_min = mv;
            }
        }
    }
    return best_min;
}

pub fn runKarpMinMeanCycle(g: *const Graph, ws: *KarpWorkspace) KarpResult {
    const n = g.n;
    for (0..n) |i| {
        ws.disc[i] = -1;
        ws.low[i] = 0;
        ws.on_stack[i] = false;
        ws.scc_id[i] = -1;
    }

    // Iterative Tarjan SCC to keep Wasm stack tiny
    var timer: i32 = 0;
    var scc_count: u32 = 0;
    var cyclic_sccs: u32 = 0;
    var t_sp: usize = 0;

    var dfs_v: [MAX_V]u16 = undefined;
    var dfs_e: [MAX_V]u32 = undefined;
    var dfs_sp: usize = 0;

    var global_best: ?Ratio = null;
    var certified = true;

    for (0..n) |start| {
        if (ws.disc[start] != -1) continue;

        ws.disc[start] = timer;
        ws.low[start] = timer;
        timer += 1;
        ws.tarjan_stack[t_sp] = @intCast(start);
        t_sp += 1;
        ws.on_stack[start] = true;

        dfs_v[0] = @intCast(start);
        dfs_e[0] = g.row_ptr[start];
        dfs_sp = 1;

        while (dfs_sp > 0) {
            const top = dfs_sp - 1;
            const u = dfs_v[top];
            const ei = dfs_e[top];

            if (ei < g.row_ptr[u + 1]) {
                dfs_e[top] = ei + 1;
                const edge = g.edges[g.edge_idx[ei]];
                const v = edge.v;
                if (ws.disc[v] == -1) {
                    ws.disc[v] = timer;
                    ws.low[v] = timer;
                    timer += 1;
                    ws.tarjan_stack[t_sp] = v;
                    t_sp += 1;
                    ws.on_stack[v] = true;
                    dfs_v[dfs_sp] = v;
                    dfs_e[dfs_sp] = g.row_ptr[v];
                    dfs_sp += 1;
                } else if (ws.on_stack[v]) {
                    if (ws.disc[v] < ws.low[u]) {
                        ws.low[u] = ws.disc[v];
                    }
                }
            } else {
                dfs_sp -= 1;
                if (dfs_sp > 0) {
                    const parent = dfs_v[dfs_sp - 1];
                    if (ws.low[u] < ws.low[parent]) {
                        ws.low[parent] = ws.low[u];
                    }
                }

                if (ws.low[u] == ws.disc[u]) {
                    var nc: usize = 0;
                    const sid: i32 = @intCast(scc_count);
                    scc_count += 1;

                    while (true) {
                        t_sp -= 1;
                        const w = ws.tarjan_stack[t_sp];
                        ws.on_stack[w] = false;
                        ws.scc_id[w] = sid;
                        ws.scc_nodes[nc] = w;
                        ws.local_id[w] = @intCast(nc);
                        nc += 1;
                        if (w == u) break;
                    }

                    // Collect edges internal to this SCC
                    var ec: usize = 0;
                    for (0..nc) |li| {
                        const orig_u = ws.scc_nodes[li];
                        for (g.row_ptr[orig_u]..g.row_ptr[orig_u + 1]) |idx| {
                            const e = g.edges[g.edge_idx[idx]];
                            if (ws.scc_id[e.v] == sid) {
                                ws.scc_edges[ec] = .{
                                    .u = ws.local_id[e.u],
                                    .v = ws.local_id[e.v],
                                    .w = e.w,
                                };
                                ec += 1;
                            }
                        }
                    }

                    if (ec > 0) {
                        cyclic_sccs += 1;
                        if (solveKarpScc(nc, ws.scc_edges[0..ec], ws)) |scc_mu| {
                            // Verify exact optimality via Bellman-Ford on this SCC
                            const neg_at_mu = hasNegativeCycleScaled(nc, ws.scc_edges[0..ec], scc_mu.den, scc_mu.num, &ws.bf_dist);
                            const neg_above_mu = hasNegativeCycleScaled(nc, ws.scc_edges[0..ec], scc_mu.den, scc_mu.num + 1, &ws.bf_dist);
                            if (neg_at_mu or !neg_above_mu) {
                                certified = false;
                            }

                            if (global_best == null or Ratio.lessThan(scc_mu, global_best.?)) {
                                global_best = scc_mu;
                            }
                        }
                    }
                }
            }
        }
    }

    return .{
        .has_cycle = global_best != null,
        .min_mean = global_best orelse .{ .num = 0, .den = 1 },
        .scc_count = scc_count,
        .cyclic_sccs = cyclic_sccs,
        .certified = certified,
    };
}
