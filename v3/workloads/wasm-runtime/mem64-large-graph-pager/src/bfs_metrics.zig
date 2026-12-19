const std = @import("std");
const csr = @import("csr_graph.zig");
const policies = @import("table64_policies.zig");

pub const GraphTopologyStats = struct {
    bfs_visited: u64,
    bfs_weighted_depth: u64,
    bfs_parity_xor: u64,
    bfs_hub_hits: u64,
    pseudo_diameter: u32,
    farthest_vertex: u32,
    dijkstra_reachable: u32,
    dijkstra_dist_sum: u64,
    scc_count: u32,
    largest_scc: u32,
    wcc_count: u32,
    largest_wcc: u32,
};

const DijkNode = struct {
    v: u32,
    dist: u64,
};

fn dijkLess(_: void, a: DijkNode, b: DijkNode) std.math.Order {
    if (a.dist < b.dist) return .lt;
    if (a.dist > b.dist) return .gt;
    return std.math.order(a.v, b.v);
}

fn bfsSweep(
    g: *const csr.CsrGraph,
    seeds: []const u32,
    dist: []u32,
    queue: []u32,
    visitor_idx: usize,
    visit_state: *policies.BfsVisitState,
) struct { farthest: u32, max_d: u32 } {
    @memset(dist, std.math.maxInt(u32));
    var head: usize = 0;
    var tail: usize = 0;

    const visitor = policies.BFS_VISITORS[visitor_idx % policies.BFS_VISITORS.len];

    for (seeds) |s| {
        const idx: usize = s % dist.len;
        if (dist[idx] == std.math.maxInt(u32)) {
            dist[idx] = 0;
            queue[tail] = @intCast(idx);
            tail += 1;
            visitor(visit_state, @intCast(idx), 0, g.outDegree(@intCast(idx)));
        }
    }

    var farthest: u32 = if (tail > 0) queue[0] else 0;
    var max_d: u32 = 0;

    while (head < tail) {
        const u = queue[head];
        head += 1;
        const du = dist[u];
        if (du > max_d or (du == max_d and u < farthest)) {
            max_d = du;
            farthest = u;
        }

        const start: usize = @intCast(g.row_ptr[u]);
        const end: usize = @intCast(g.row_ptr[@as(usize, u) + 1]);
        var e: usize = start;
        while (e < end) : (e += 1) {
            const v = g.col_idx[e];
            if (dist[v] == std.math.maxInt(u32)) {
                dist[v] = du + 1;
                queue[tail] = v;
                tail += 1;
                visitor(visit_state, v, du + 1, g.outDegree(v));
            }
        }
    }

    return .{ .farthest = farthest, .max_d = max_d };
}

fn runDijkstra(
    alloc: std.mem.Allocator,
    g: *const csr.CsrGraph,
    source: u32,
) !struct { reachable: u32, dist_sum: u64 } {
    const n: usize = @intCast(g.num_vertices);
    const INF: u64 = std.math.maxInt(u64);
    const dist = try alloc.alloc(u64, n);
    @memset(dist, INF);

    var pq: std.PriorityQueue(DijkNode, void, dijkLess) = .empty;
    dist[source] = 0;
    try pq.push(alloc, .{ .v = source, .dist = 0 });

    while (pq.pop()) |cur| {
        if (cur.dist > dist[cur.v]) continue;
        const start: usize = @intCast(g.row_ptr[cur.v]);
        const end: usize = @intCast(g.row_ptr[@as(usize, cur.v) + 1]);
        var e: usize = start;
        while (e < end) : (e += 1) {
            const nxt = g.col_idx[e];
            const nd = cur.dist + @as(u64, g.weights[e]);
            if (nd < dist[nxt]) {
                dist[nxt] = nd;
                try pq.push(alloc, .{ .v = nxt, .dist = nd });
            }
        }
    }

    var reachable: u32 = 0;
    var dist_sum: u64 = 0;
    for (dist) |d| {
        if (d != INF) {
            reachable += 1;
            dist_sum +%= d;
        }
    }
    return .{ .reachable = reachable, .dist_sum = dist_sum };
}

const TarjanFrame = struct {
    u: u32,
    edge_idx: usize,
};

fn runTarjanScc(alloc: std.mem.Allocator, g: *const csr.CsrGraph) !struct { count: u32, largest: u32 } {
    const n: usize = @intCast(g.num_vertices);
    const UNVISITED: u32 = std.math.maxInt(u32);

    const indices = try alloc.alloc(u32, n);
    const lowlink = try alloc.alloc(u32, n);
    const on_stack = try alloc.alloc(bool, n);
    const tarjan_stack = try alloc.alloc(u32, n);
    const call_stack = try alloc.alloc(TarjanFrame, n);

    @memset(indices, UNVISITED);
    @memset(lowlink, 0);
    @memset(on_stack, false);

    var cur_idx: u32 = 0;
    var t_top: usize = 0;
    var c_top: usize = 0;
    var scc_count: u32 = 0;
    var largest_scc: u32 = 0;

    var start_v: usize = 0;
    while (start_v < n) : (start_v += 1) {
        if (indices[start_v] != UNVISITED) continue;

        const root: u32 = @intCast(start_v);
        indices[root] = cur_idx;
        lowlink[root] = cur_idx;
        cur_idx += 1;
        tarjan_stack[t_top] = root;
        t_top += 1;
        on_stack[root] = true;

        call_stack[c_top] = .{
            .u = root,
            .edge_idx = @intCast(g.row_ptr[root]),
        };
        c_top += 1;

        while (c_top > 0) {
            const top = &call_stack[c_top - 1];
            const u = top.u;
            const end_e: usize = @intCast(g.row_ptr[@as(usize, u) + 1]);

            if (top.edge_idx < end_e) {
                const v = g.col_idx[top.edge_idx];
                top.edge_idx += 1;
                if (indices[v] == UNVISITED) {
                    indices[v] = cur_idx;
                    lowlink[v] = cur_idx;
                    cur_idx += 1;
                    tarjan_stack[t_top] = v;
                    t_top += 1;
                    on_stack[v] = true;
                    call_stack[c_top] = .{
                        .u = v,
                        .edge_idx = @intCast(g.row_ptr[v]),
                    };
                    c_top += 1;
                } else if (on_stack[v]) {
                    if (indices[v] < lowlink[u]) lowlink[u] = indices[v];
                }
            } else {
                if (lowlink[u] == indices[u]) {
                    var sz: u32 = 0;
                    while (t_top > 0) {
                        t_top -= 1;
                        const w = tarjan_stack[t_top];
                        on_stack[w] = false;
                        sz += 1;
                        if (w == u) break;
                    }
                    scc_count += 1;
                    if (sz > largest_scc) largest_scc = sz;
                }
                c_top -= 1;
                if (c_top > 0) {
                    const parent = call_stack[c_top - 1].u;
                    if (lowlink[u] < lowlink[parent]) lowlink[parent] = lowlink[u];
                }
            }
        }
    }

    return .{ .count = scc_count, .largest = largest_scc };
}

fn dsuFind(parent: []u32, x_in: u32) u32 {
    var x = x_in;
    while (parent[x] != x) {
        parent[x] = parent[parent[x]];
        x = parent[x];
    }
    return x;
}

fn runWcc(alloc: std.mem.Allocator, g: *const csr.CsrGraph) !struct { count: u32, largest: u32 } {
    const n: usize = @intCast(g.num_vertices);
    const parent = try alloc.alloc(u32, n);
    const size = try alloc.alloc(u32, n);
    for (0..n) |i| {
        parent[i] = @intCast(i);
        size[i] = 1;
    }

    var u: usize = 0;
    while (u < n) : (u += 1) {
        const start: usize = @intCast(g.row_ptr[u]);
        const end: usize = @intCast(g.row_ptr[u + 1]);
        var e: usize = start;
        while (e < end) : (e += 1) {
            const v = g.col_idx[e];
            var ru = dsuFind(parent, @intCast(u));
            var rv = dsuFind(parent, v);
            if (ru != rv) {
                if (size[ru] < size[rv]) {
                    const tmp = ru;
                    ru = rv;
                    rv = tmp;
                }
                parent[rv] = ru;
                size[ru] += size[rv];
            }
        }
    }

    var count: u32 = 0;
    var largest: u32 = 0;
    for (0..n) |i| {
        if (parent[i] == i) {
            count += 1;
            if (size[i] > largest) largest = size[i];
        }
    }
    return .{ .count = count, .largest = largest };
}

pub fn analyzeTopology(
    alloc: std.mem.Allocator,
    g: *const csr.CsrGraph,
    seeds: []const u32,
) !GraphTopologyStats {
    const n: usize = @intCast(g.num_vertices);
    const dist = try alloc.alloc(u32, n);
    const queue = try alloc.alloc(u32, n);

    var visit_state = policies.BfsVisitState{
        .visited_count = 0,
        .weighted_depth_sum = 0,
        .parity_xor = 0x243f6a8885a308d3,
        .hub_hits = 0,
        .max_depth = 0,
    };

    // Pass 1: Multi-source BFS using visitor policy 0
    const s1 = bfsSweep(g, seeds, dist, queue, 0, &visit_state);
    // Pass 2: Double-sweep from farthest vertex using visitor policy 1
    const single_seed = [1]u32{s1.farthest};
    const s2 = bfsSweep(g, &single_seed, dist, queue, 1, &visit_state);
    // Pass 3: Sweep from midpoint vertex using visitor policy 2
    const mid_seed = [1]u32{@intCast((@as(usize, s2.farthest) + n / 2) % n)};
    _ = bfsSweep(g, &mid_seed, dist, queue, 2, &visit_state);

    const dijk = try runDijkstra(alloc, g, seeds[0] % @as(u32, @intCast(n)));
    const scc = try runTarjanScc(alloc, g);
    const wcc = try runWcc(alloc, g);

    return GraphTopologyStats{
        .bfs_visited = visit_state.visited_count,
        .bfs_weighted_depth = visit_state.weighted_depth_sum,
        .bfs_parity_xor = visit_state.parity_xor,
        .bfs_hub_hits = visit_state.hub_hits,
        .pseudo_diameter = s2.max_d,
        .farthest_vertex = s2.farthest,
        .dijkstra_reachable = dijk.reachable,
        .dijkstra_dist_sum = dijk.dist_sum,
        .scc_count = scc.count,
        .largest_scc = scc.largest,
        .wcc_count = wcc.count,
        .largest_wcc = wcc.largest,
    };
}
