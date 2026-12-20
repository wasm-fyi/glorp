const std = @import("std");
const lattice = @import("lattice.zig");

const INF_COST: i64 = std.math.maxInt(i64) / 4;
const NULL_NODE: u32 = std.math.maxInt(u32);

/// Persistent leftist heap node storing a sidetrack edge and its penalty delta
const HeapNode = struct {
    delta: i64,
    edge_idx: u32,
    left: u32,
    right: u32,
    npl: u32, // null-path length
};

const SidetrackChain = struct {
    edge_idx: u32,
    prev_chain: u32,
};

const PathState = struct {
    cost: i64,
    h_node: u32,
    chain_id: u32,
};

pub const KBestResult = struct {
    k_found: u32,
    costs: []i64,
    path_hashes: []u64,
    viterbi_best: i64,
    heap_nodes_used: u32,
};

fn minHeapPush(comptime T: type, list: *std.ArrayList(T), alloc: std.mem.Allocator, item: T, comptime lessFn: fn (T, T) bool) !void {
    try list.append(alloc, item);
    var idx = list.items.len - 1;
    while (idx > 0) {
        const p = (idx - 1) >> 1;
        if (!lessFn(list.items[idx], list.items[p])) break;
        const tmp = list.items[p];
        list.items[p] = list.items[idx];
        list.items[idx] = tmp;
        idx = p;
    }
}

fn minHeapPop(comptime T: type, list: *std.ArrayList(T), comptime lessFn: fn (T, T) bool) T {
    const top = list.items[0];
    const last = list.pop().?;
    if (list.items.len > 0) {
        var idx: usize = 0;
        const n = list.items.len;
        while (true) {
            const l = idx * 2 + 1;
            const r = l + 1;
            if (l >= n) break;
            var best = l;
            if (r < n and lessFn(list.items[r], list.items[l])) best = r;
            if (!lessFn(list.items[best], last)) break;
            list.items[idx] = list.items[best];
            idx = best;
        }
        list.items[idx] = last;
    }
    return top;
}

const DijkItem = struct { d: i64, u: u32 };
fn dijkLess(a: DijkItem, b: DijkItem) bool {
    if (a.d != b.d) return a.d < b.d;
    return a.u < b.u;
}

fn pathLess(a: PathState, b: PathState) bool {
    if (a.cost != b.cost) return a.cost < b.cost;
    if (a.h_node != b.h_node) return a.h_node < b.h_node;
    return a.chain_id < b.chain_id;
}

fn mergeLeftist(
    pool: *std.ArrayList(HeapNode),
    alloc: std.mem.Allocator,
    a_in: u32,
    b_in: u32,
) !u32 {
    if (a_in == NULL_NODE) return b_in;
    if (b_in == NULL_NODE) return a_in;

    var a = a_in;
    var b = b_in;
    const na = pool.items[a];
    const nb = pool.items[b];
    if (nb.delta < na.delta or (nb.delta == na.delta and nb.edge_idx < na.edge_idx)) {
        const tmp = a;
        a = b;
        b = tmp;
    }

    const root = pool.items[a];
    const merged_right = try mergeLeftist(pool, alloc, root.right, b);
    var left_idx = root.left;
    var right_idx = merged_right;

    const npl_l: u32 = if (left_idx == NULL_NODE) 0 else pool.items[left_idx].npl;
    const npl_r: u32 = if (right_idx == NULL_NODE) 0 else pool.items[right_idx].npl;
    if (npl_l < npl_r) {
        const tmp = left_idx;
        left_idx = right_idx;
        right_idx = tmp;
    }
    const new_npl: u32 = 1 + @min(npl_l, npl_r);

    const new_id: u32 = @intCast(pool.items.len);
    try pool.append(alloc, .{
        .delta = root.delta,
        .edge_idx = root.edge_idx,
        .left = left_idx,
        .right = right_idx,
        .npl = new_npl,
    });
    return new_id;
}

/// Forward Viterbi DP check over topological order for ground-truth shortest cost
fn forwardViterbiCost(alloc: std.mem.Allocator, lat: *const lattice.Lattice) !i64 {
    const dp = try alloc.alloc(i64, lat.n_nodes);
    @memset(dp, INF_COST);
    dp[lat.source] = 0;

    for (0..lat.n_nodes) |u_idx| {
        if (dp[u_idx] >= INF_COST) continue;
        const start = lat.out_head[u_idx];
        const end = lat.out_head[u_idx + 1];
        for (start..end) |pos| {
            const e = lat.edges[lat.out_edges[pos]];
            const cand = dp[u_idx] + e.cost;
            if (cand < dp[e.to]) dp[e.to] = cand;
        }
    }
    return dp[lat.sink];
}

pub fn decodeKBestEppstein(
    alloc: std.mem.Allocator,
    lat: *const lattice.Lattice,
    k_max: u32,
) !KBestResult {
    const n = lat.n_nodes;
    const dist = try alloc.alloc(i64, n);
    const tree_edge = try alloc.alloc(u32, n);
    @memset(dist, INF_COST);
    @memset(tree_edge, NULL_NODE);

    // 1. Reverse Dijkstra from sink to compute shortest-path tree T
    var pq: std.ArrayList(DijkItem) = .empty;
    dist[lat.sink] = 0;
    try minHeapPush(DijkItem, &pq, alloc, .{ .d = 0, .u = lat.sink }, dijkLess);

    while (pq.items.len > 0) {
        const cur = minHeapPop(DijkItem, &pq, dijkLess);
        if (cur.d > dist[cur.u]) continue;
        const s = lat.in_head[cur.u];
        const e = lat.in_head[cur.u + 1];
        for (s..e) |pos| {
            const ei = lat.in_edges[pos];
            const edge = lat.edges[ei];
            const nd = cur.d + edge.cost;
            if (nd < dist[edge.from]) {
                dist[edge.from] = nd;
                tree_edge[edge.from] = ei;
                try minHeapPush(DijkItem, &pq, alloc, .{ .d = nd, .u = edge.from }, dijkLess);
            }
        }
    }

    const viterbi_best = try forwardViterbiCost(alloc, lat);
    if (dist[lat.source] != viterbi_best) @trap();

    // 2. Build persistent leftist heaps H_G(u) along shortest-path tree T (reverse topological / distance order)
    var order = try alloc.alloc(u32, n);
    for (0..n) |i| order[i] = @intCast(i);
    std.mem.sort(u32, order, dist, struct {
        pub fn less(d: []i64, a: u32, b: u32) bool {
            if (d[a] != d[b]) return d[a] < d[b];
            return a < b;
        }
    }.less);

    var heap_pool: std.ArrayList(HeapNode) = .empty;
    try heap_pool.ensureTotalCapacity(alloc, lat.edges.len * 4);

    const h_out = try alloc.alloc(u32, n);
    const h_g = try alloc.alloc(u32, n);
    @memset(h_out, NULL_NODE);
    @memset(h_g, NULL_NODE);

    for (order) |u| {
        if (dist[u] >= INF_COST) continue;
        // Build H_out(u) from all non-tree outgoing edges at u
        const s = lat.out_head[u];
        const e = lat.out_head[u + 1];
        for (s..e) |pos| {
            const ei = lat.out_edges[pos];
            if (ei == tree_edge[u]) continue;
            const edge = lat.edges[ei];
            if (dist[edge.to] >= INF_COST) continue;
            const delta = edge.cost + dist[edge.to] - dist[u];
            if (delta < 0) @trap();
            const nid: u32 = @intCast(heap_pool.items.len);
            try heap_pool.append(alloc, .{
                .delta = delta,
                .edge_idx = ei,
                .left = NULL_NODE,
                .right = NULL_NODE,
                .npl = 1,
            });
            h_out[u] = try mergeLeftist(&heap_pool, alloc, h_out[u], nid);
        }

        // Merge H_out(u) with H_G(tree_next(u)) persistently
        const parent_hg: u32 = if (tree_edge[u] != NULL_NODE) h_g[lat.edges[tree_edge[u]].to] else NULL_NODE;
        h_g[u] = try mergeLeftist(&heap_pool, alloc, h_out[u], parent_hg);
    }

    // 3. Extract K shortest paths via Eppstein's path-state heap
    var chains: std.ArrayList(SidetrackChain) = .empty;
    var path_pq: std.ArrayList(PathState) = .empty;
    var costs = try alloc.alloc(i64, k_max);
    var hashes = try alloc.alloc(u64, k_max);

    // Path 0 is the shortest path in T (zero sidetracks)
    var found: u32 = 0;
    costs[found] = dist[lat.source];
    hashes[found] = try verifyAndHashPath(alloc, lat, tree_edge, chains.items, NULL_NODE, costs[found]);
    found += 1;

    if (h_g[lat.source] != NULL_NODE and k_max > 1) {
        const root_h = h_g[lat.source];
        try minHeapPush(PathState, &path_pq, alloc, .{
            .cost = dist[lat.source] + heap_pool.items[root_h].delta,
            .h_node = root_h,
            .chain_id = NULL_NODE,
        }, pathLess);
    }

    while (found < k_max and path_pq.items.len > 0) {
        const cur = minHeapPop(PathState, &path_pq, pathLess);
        const hnode = heap_pool.items[cur.h_node];

        // Materialize new sidetrack chain ending with hnode.edge_idx
        const new_chain_id: u32 = @intCast(chains.items.len);
        try chains.append(alloc, .{
            .edge_idx = hnode.edge_idx,
            .prev_chain = cur.chain_id,
        });

        const phash = try verifyAndHashPath(alloc, lat, tree_edge, chains.items, new_chain_id, cur.cost);
        // Verify uniqueness (zero duplicate edge sequences)
        for (0..found) |prev| {
            if (hashes[prev] == phash) @trap();
        }
        // Verify monotonic non-decreasing cost
        if (cur.cost < costs[found - 1]) @trap();

        costs[found] = cur.cost;
        hashes[found] = phash;
        found += 1;

        // Branch 1: replace current sidetrack with left/right heap children in H_G
        if (hnode.left != NULL_NODE) {
            const lc = heap_pool.items[hnode.left];
            try minHeapPush(PathState, &path_pq, alloc, .{
                .cost = cur.cost - hnode.delta + lc.delta,
                .h_node = hnode.left,
                .chain_id = cur.chain_id,
            }, pathLess);
        }
        if (hnode.right != NULL_NODE) {
            const rc = heap_pool.items[hnode.right];
            try minHeapPush(PathState, &path_pq, alloc, .{
                .cost = cur.cost - hnode.delta + rc.delta,
                .h_node = hnode.right,
                .chain_id = cur.chain_id,
            }, pathLess);
        }

        // Branch 2: append next sidetrack starting from endpoint of hnode.edge_idx
        const next_u = lat.edges[hnode.edge_idx].to;
        if (h_g[next_u] != NULL_NODE) {
            const nh = h_g[next_u];
            try minHeapPush(PathState, &path_pq, alloc, .{
                .cost = cur.cost + heap_pool.items[nh].delta,
                .h_node = nh,
                .chain_id = new_chain_id,
            }, pathLess);
        }
    }

    return .{
        .k_found = found,
        .costs = costs[0..found],
        .path_hashes = hashes[0..found],
        .viterbi_best = viterbi_best,
        .heap_nodes_used = @intCast(heap_pool.items.len),
    };
}

fn verifyAndHashPath(
    alloc: std.mem.Allocator,
    lat: *const lattice.Lattice,
    tree_edge: []const u32,
    chains: []const SidetrackChain,
    chain_id: u32,
    expected_cost: i64,
) !u64 {
    // Collect sidetrack edges in forward order
    var sidetracks: std.ArrayList(u32) = .empty;
    var cid = chain_id;
    while (cid != NULL_NODE) {
        const ch = chains[cid];
        try sidetracks.append(alloc, ch.edge_idx);
        cid = ch.prev_chain;
    }

    var hasher = std.hash.Wyhash.init(0xE9957E1234567890);
    var cur_node: u32 = lat.source;
    var total_cost: i64 = 0;

    var st_idx: usize = sidetracks.items.len;
    while (st_idx > 0) {
        st_idx -= 1;
        const sei = sidetracks.items[st_idx];
        const se = lat.edges[sei];
        // Follow shortest-path tree T until reaching se.from
        while (cur_node != se.from) {
            const tei = tree_edge[cur_node];
            if (tei == NULL_NODE) @trap();
            const te = lat.edges[tei];
            total_cost += te.cost;
            hasher.update(std.mem.asBytes(&tei));
            cur_node = te.to;
        }
        // Traverse sidetrack edge se
        total_cost += se.cost;
        hasher.update(std.mem.asBytes(&sei));
        cur_node = se.to;
    }

    // Follow shortest-path tree T to sink
    while (cur_node != lat.sink) {
        const tei = tree_edge[cur_node];
        if (tei == NULL_NODE) @trap();
        const te = lat.edges[tei];
        total_cost += te.cost;
        hasher.update(std.mem.asBytes(&tei));
        cur_node = te.to;
    }

    if (total_cost != expected_cost) @trap();
    return hasher.final();
}
