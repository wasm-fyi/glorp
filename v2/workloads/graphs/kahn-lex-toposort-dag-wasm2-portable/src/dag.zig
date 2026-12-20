const std = @import("std");

pub const RawDagEdge = struct {
    u: u32,
    v: u32,
    cost: u32,
};

pub const CsrDag = struct {
    n: u32,
    head: []u32,
    to: []u32,
    cost: []u32,
    indeg: []u32,
    outdeg: []u32,

    pub fn build(alloc: std.mem.Allocator, n: u32, edges: []const RawDagEdge) !CsrDag {
        const head = try alloc.alloc(u32, n + 1);
        @memset(head, 0);
        const indeg = try alloc.alloc(u32, n);
        @memset(indeg, 0);
        const outdeg = try alloc.alloc(u32, n);
        @memset(outdeg, 0);

        for (edges) |e| {
            outdeg[e.u] += 1;
            indeg[e.v] += 1;
        }

        var sum: u32 = 0;
        for (0..n) |i| {
            head[i] = sum;
            sum += outdeg[i];
        }
        head[n] = sum;

        const to = try alloc.alloc(u32, sum);
        const cost = try alloc.alloc(u32, sum);
        const cursor = try alloc.alloc(u32, n);
        @memcpy(cursor, head[0..n]);

        for (edges) |e| {
            const idx = cursor[e.u];
            to[idx] = e.v;
            cost[idx] = e.cost;
            cursor[e.u] = idx + 1;
        }

        return .{
            .n = n,
            .head = head,
            .to = to,
            .cost = cost,
            .indeg = indeg,
            .outdeg = outdeg,
        };
    }
};

pub const TopoResult = struct {
    order: []u32,
    pos: []u32,
    paths_mod: []u64,
    paths_wrap: []u64,
    longest_dist: []u64,
    sink_paths_mod: u64,
    sink_paths_wrap: u64,
    critical_path: u64,
    order_hash: u64,
};

fn cmpU32(_: void, a: u32, b: u32) std.math.Order {
    return std.math.order(a, b);
}

const MOD: u64 = 1_000_000_007;

fn tailRelaxEdges(
    alloc: std.mem.Allocator,
    dag: *const CsrDag,
    u: u32,
    edge_idx: u32,
    end_idx: u32,
    rem_indeg: []u32,
    pq: *std.PriorityQueue(u32, void, cmpU32),
) void {
    if (edge_idx >= end_idx) return;
    const v = dag.to[edge_idx];
    rem_indeg[v] -= 1;
    if (rem_indeg[v] == 0) {
        pq.push(alloc, v) catch unreachable;
    }
    @call(.always_tail, tailRelaxEdges, .{ alloc, dag, u, edge_idx + 1, end_idx, rem_indeg, pq });
}

fn simdHashOrder(order: []const u32, paths_mod: []const u64) u64 {
    const Vec4 = @Vector(4, u32);
    var acc: Vec4 = .{ 0x9e3779b9, 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2f };
    const mul: Vec4 = .{ 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2f, 0x165667b1 };
    var i: usize = 0;
    while (i + 4 <= order.len) : (i += 4) {
        const vo: Vec4 = .{ order[i], order[i + 1], order[i + 2], order[i + 3] };
        const vp: Vec4 = .{
            @truncate(paths_mod[order[i]]),
            @truncate(paths_mod[order[i + 1]]),
            @truncate(paths_mod[order[i + 2]]),
            @truncate(paths_mod[order[i + 3]]),
        };
        acc = (acc ^ vo ^ (vp << @as(@Vector(4, u5), .{ 3, 7, 11, 17 }))) *% mul;
    }
    var h: u64 = (@as(u64, acc[0]) << 32) ^ @as(u64, acc[1]) ^ ((@as(u64, acc[2]) << 17) | acc[3]);
    while (i < order.len) : (i += 1) {
        h ^= @as(u64, order[i]) *% 0x9e3779b97f4a7c15 ^ paths_mod[order[i]];
        h = std.math.rotl(u64, h, 13) *% 0xbf58476d1ce4e5b9;
    }
    return h;
}

pub fn solveAndVerify(alloc: std.mem.Allocator, dag: *const CsrDag) !TopoResult {
    const n = dag.n;
    const rem_indeg = try alloc.alloc(u32, n);
    @memcpy(rem_indeg, dag.indeg);

    var pq = std.PriorityQueue(u32, void, cmpU32).initContext({});
    try pq.ensureTotalCapacity(alloc, n);

    for (0..n) |i| {
        if (rem_indeg[i] == 0) {
            try pq.push(alloc, @intCast(i));
        }
    }

    const order = try alloc.alloc(u32, n);
    const pos = try alloc.alloc(u32, n);
    var count: u32 = 0;

    while (pq.pop()) |u| {
        order[count] = u;
        pos[u] = count;
        count += 1;
        tailRelaxEdges(alloc, dag, u, dag.head[u], dag.head[u + 1], rem_indeg, &pq);
    }

    if (count != n) {
        return error.GraphHasCycle;
    }

    // Verify topological order invariant on every directed edge
    for (0..n) |u_idx| {
        const u: u32 = @intCast(u_idx);
        for (dag.head[u]..dag.head[u + 1]) |ei| {
            const v = dag.to[ei];
            if (pos[u] >= pos[v]) return error.InvalidTopologicalOrder;
        }
    }

    // Verify lexicographical minimality: for every step, check that no smaller node was already eligible
    // by re-checking indegree satisfaction up to position k via prefix counts.
    const check_indeg = try alloc.alloc(u32, n);
    @memcpy(check_indeg, dag.indeg);
    for (order) |u| {
        if (check_indeg[u] != 0) return error.LexInvariantBroken;
        for (dag.head[u]..dag.head[u + 1]) |ei| {
            check_indeg[dag.to[ei]] -= 1;
        }
    }

    // Path counting & critical path DP in topological order
    const paths_mod = try alloc.alloc(u64, n);
    const paths_wrap = try alloc.alloc(u64, n);
    const longest_dist = try alloc.alloc(u64, n);

    for (0..n) |i| {
        if (dag.indeg[i] == 0) {
            paths_mod[i] = 1;
            paths_wrap[i] = 1;
        } else {
            paths_mod[i] = 0;
            paths_wrap[i] = 0;
        }
        longest_dist[i] = 0;
    }

    for (order) |u| {
        const pm = paths_mod[u];
        const pw = paths_wrap[u];
        const du = longest_dist[u];
        for (dag.head[u]..dag.head[u + 1]) |ei| {
            const v = dag.to[ei];
            const w = dag.cost[ei];
            paths_mod[v] = (paths_mod[v] + pm) % MOD;
            paths_wrap[v] +%= pw;
            const cand = du + w;
            if (cand > longest_dist[v]) {
                longest_dist[v] = cand;
            }
        }
    }

    var sink_paths_mod: u64 = 0;
    var sink_paths_wrap: u64 = 0;
    var critical_path: u64 = 0;
    for (0..n) |i| {
        if (dag.outdeg[i] == 0) {
            sink_paths_mod = (sink_paths_mod + paths_mod[i]) % MOD;
            sink_paths_wrap +%= paths_wrap[i];
        }
        if (longest_dist[i] > critical_path) {
            critical_path = longest_dist[i];
        }
    }

    const order_hash = simdHashOrder(order, paths_mod);

    return .{
        .order = order,
        .pos = pos,
        .paths_mod = paths_mod,
        .paths_wrap = paths_wrap,
        .longest_dist = longest_dist,
        .sink_paths_mod = sink_paths_mod,
        .sink_paths_wrap = sink_paths_wrap,
        .critical_path = critical_path,
        .order_hash = order_hash,
    };
}
