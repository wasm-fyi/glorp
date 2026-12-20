const std = @import("std");
const graph = @import("graph.zig");
const Graph = graph.Graph;

pub const LOG_MAX: usize = 12;

const DisjointSet = struct {
    parent: []u32,

    fn init(alloc: std.mem.Allocator, n: u32) !DisjointSet {
        const p = try alloc.alloc(u32, n);
        for (0..n) |i| p[i] = @intCast(i);
        return .{ .parent = p };
    }

    fn find(self: *DisjointSet, x_in: u32) u32 {
        var x = x_in;
        while (self.parent[x] != x) {
            self.parent[x] = self.parent[self.parent[x]];
            x = self.parent[x];
        }
        return x;
    }

    fn unite(self: *DisjointSet, a: u32, b: u32) void {
        const ra = self.find(a);
        const rb = self.find(b);
        if (ra != rb) {
            if (ra < rb) self.parent[rb] = ra else self.parent[ra] = rb;
        }
    }
};

pub const BlockCutAndBridgeTree = struct {
    n: u32,
    num_blocks: u32,
    num_cut_vertices: u32,
    num_bridges: u32,
    num_2ecc: u32,

    is_cut: []bool,
    is_bridge: []bool,
    vertex_block: []u32, // for non-cut vertices with degree>0, its unique block id; 0xFFFF_FFFF if isolated

    // Block-Cut Tree: nodes 0..n-1 represent vertices (only cut vertices are internal BCT nodes),
    // nodes n .. n + num_blocks - 1 represent block nodes.
    // Every original vertex v maps to bct_rep[v] = v (if cut or isolated) else n + vertex_block[v].
    bct_total_nodes: u32,
    bct_rep: []u32,
    bct_depth: []u32,
    bct_comp: []u32,
    bct_up: [LOG_MAX][]u32,

    // Bridge Tree (2-ECC nodes 0 .. num_2ecc - 1)
    comp_2ecc: []u32,
    bt_depth: []u32,
    bt_comp: []u32,
    bt_up: [LOG_MAX][]u32,

    pub fn build(alloc: std.mem.Allocator, g: *const Graph) !BlockCutAndBridgeTree {
        const n = g.n;
        const m: u32 = @intCast(g.edges.items.len);

        const tin = try alloc.alloc(u32, n);
        const low = try alloc.alloc(u32, n);
        @memset(tin, 0);
        @memset(low, 0);

        const is_cut = try alloc.alloc(bool, n);
        @memset(is_cut, false);
        const is_bridge = try alloc.alloc(bool, m);
        @memset(is_bridge, false);
        const vertex_block = try alloc.alloc(u32, n);
        @memset(vertex_block, 0xFFFF_FFFF);

        var v_stack: std.ArrayListUnmanaged(u32) = .empty;
        var bct_edges: std.ArrayListUnmanaged(graph.Edge) = .empty;
        var block_verts_seen = try alloc.alloc(u32, n);
        @memset(block_verts_seen, 0xFFFF_FFFF);

        var timer: u32 = 0;
        var num_blocks: u32 = 0;

        // Iterative Tarjan DFS stack frame
        const Frame = struct {
            u: u32,
            parent_edge: u32,
            parent_v: u32,
            edge_idx: u32,
            child_count: u32,
        };
        var dfs_stack: std.ArrayListUnmanaged(Frame) = .empty;

        for (0..n) |root_usize| {
            const root: u32 = @intCast(root_usize);
            if (tin[root] != 0) continue;

            timer += 1;
            tin[root] = timer;
            low[root] = timer;
            try v_stack.append(alloc, root);
            try dfs_stack.append(alloc, .{
                .u = root,
                .parent_edge = 0xFFFF_FFFF,
                .parent_v = 0xFFFF_FFFF,
                .edge_idx = g.head[root],
                .child_count = 0,
            });

            while (dfs_stack.items.len > 0) {
                const top_idx = dfs_stack.items.len - 1;
                const u = dfs_stack.items[top_idx].u;
                const end_e = g.head[u + 1];

                if (dfs_stack.items[top_idx].edge_idx < end_e) {
                    const adj_e = g.adj[dfs_stack.items[top_idx].edge_idx];
                    dfs_stack.items[top_idx].edge_idx += 1;

                    if (adj_e.edge_id == dfs_stack.items[top_idx].parent_edge) continue;

                    const to = adj_e.to;
                    if (tin[to] != 0) {
                        if (tin[to] < low[u]) low[u] = tin[to];
                    } else {
                        dfs_stack.items[top_idx].child_count += 1;
                        timer += 1;
                        tin[to] = timer;
                        low[to] = timer;
                        try v_stack.append(alloc, to);
                        try dfs_stack.append(alloc, .{
                            .u = to,
                            .parent_edge = adj_e.edge_id,
                            .parent_v = u,
                            .edge_idx = g.head[to],
                            .child_count = 0,
                        });
                    }
                } else {
                    const frame = dfs_stack.pop().?;
                    const p = frame.parent_v;
                    if (p != 0xFFFF_FFFF) {
                        if (low[u] < low[p]) low[p] = low[u];
                        if (low[u] > tin[p]) {
                            is_bridge[frame.parent_edge] = true;
                        }
                        if (low[u] >= tin[p]) {
                            if (p != root or dfs_stack.items[dfs_stack.items.len - 1].child_count > 1) {
                                is_cut[p] = true;
                            }
                            // Pop vertices belonging to this biconnected block
                            const b_id = num_blocks;
                            num_blocks += 1;
                            const b_node = n + b_id;

                            if (block_verts_seen[p] != b_id) {
                                block_verts_seen[p] = b_id;
                                try bct_edges.append(alloc, .{ .u = p, .v = b_node });
                                vertex_block[p] = b_id;
                            }
                            while (v_stack.items.len > 0) {
                                const w = v_stack.pop().?;
                                if (block_verts_seen[w] != b_id) {
                                    block_verts_seen[w] = b_id;
                                    try bct_edges.append(alloc, .{ .u = w, .v = b_node });
                                    vertex_block[w] = b_id;
                                }
                                if (w == u) break;
                            }
                        }
                    } else {
                        // Pop root if isolated
                        if (v_stack.items.len > 0 and v_stack.items[v_stack.items.len - 1] == root) {
                            _ = v_stack.pop();
                        }
                    }
                }
            }
        }

        var num_cut_vertices: u32 = 0;
        for (0..n) |i| {
            if (is_cut[i]) num_cut_vertices += 1;
        }
        var num_bridges: u32 = 0;
        for (0..m) |i| {
            if (is_bridge[i]) num_bridges += 1;
        }

        // Build Block-Cut Tree adjacency & binary lifting
        const bct_total_nodes = n + num_blocks;
        const bct_rep = try alloc.alloc(u32, n);
        for (0..n) |i| {
            if (is_cut[i] or vertex_block[i] == 0xFFFF_FFFF) {
                bct_rep[i] = @intCast(i);
            } else {
                bct_rep[i] = n + vertex_block[i];
            }
        }

        const bct_graph = try Graph.build(alloc, bct_total_nodes, bct_edges.items);
        const bct_depth = try alloc.alloc(u32, bct_total_nodes);
        const bct_comp = try alloc.alloc(u32, bct_total_nodes);
        @memset(bct_comp, 0xFFFF_FFFF);
        var bct_up: [LOG_MAX][]u32 = undefined;
        for (0..LOG_MAX) |k| {
            bct_up[k] = try alloc.alloc(u32, bct_total_nodes);
        }

        try buildLcaForest(alloc, &bct_graph, bct_depth, bct_comp, &bct_up);

        // Build 2-Edge-Connected Components via Union-Find on non-bridge edges
        var dsu = try DisjointSet.init(alloc, n);
        for (g.edges.items, 0..) |e, eid| {
            if (!is_bridge[eid]) {
                dsu.unite(e.u, e.v);
            }
        }

        const root_to_id = try alloc.alloc(u32, n);
        @memset(root_to_id, 0xFFFF_FFFF);
        const comp_2ecc = try alloc.alloc(u32, n);
        var num_2ecc: u32 = 0;
        for (0..n) |i| {
            const r = dsu.find(@intCast(i));
            if (root_to_id[r] == 0xFFFF_FFFF) {
                root_to_id[r] = num_2ecc;
                num_2ecc += 1;
            }
            comp_2ecc[i] = root_to_id[r];
        }

        var bt_edges: std.ArrayListUnmanaged(graph.Edge) = .empty;
        for (g.edges.items, 0..) |e, eid| {
            if (is_bridge[eid]) {
                try bt_edges.append(alloc, .{
                    .u = comp_2ecc[e.u],
                    .v = comp_2ecc[e.v],
                });
            }
        }
        const bt_graph = try Graph.build(alloc, num_2ecc, bt_edges.items);
        const bt_depth = try alloc.alloc(u32, num_2ecc);
        const bt_comp = try alloc.alloc(u32, num_2ecc);
        @memset(bt_comp, 0xFFFF_FFFF);
        var bt_up: [LOG_MAX][]u32 = undefined;
        for (0..LOG_MAX) |k| {
            bt_up[k] = try alloc.alloc(u32, num_2ecc);
        }

        try buildLcaForest(alloc, &bt_graph, bt_depth, bt_comp, &bt_up);

        return .{
            .n = n,
            .num_blocks = num_blocks,
            .num_cut_vertices = num_cut_vertices,
            .num_bridges = num_bridges,
            .num_2ecc = num_2ecc,
            .is_cut = is_cut,
            .is_bridge = is_bridge,
            .vertex_block = vertex_block,
            .bct_total_nodes = bct_total_nodes,
            .bct_rep = bct_rep,
            .bct_depth = bct_depth,
            .bct_comp = bct_comp,
            .bct_up = bct_up,
            .comp_2ecc = comp_2ecc,
            .bt_depth = bt_depth,
            .bt_comp = bt_comp,
            .bt_up = bt_up,
        };
    }

    pub fn bridgesBetween(self: *const BlockCutAndBridgeTree, u: u32, v: u32) u32 {
        const cu = self.comp_2ecc[u];
        const cv = self.comp_2ecc[v];
        if (self.bt_comp[cu] != self.bt_comp[cv]) return 0xFFFF_FFFF;
        const anc = lca(&self.bt_up, self.bt_depth, cu, cv);
        return self.bt_depth[cu] + self.bt_depth[cv] - 2 * self.bt_depth[anc];
    }

    pub fn isCutOnPath(self: *const BlockCutAndBridgeTree, u: u32, v: u32, x: u32) bool {
        if (x == u or x == v) return true;
        if (!self.is_cut[x]) return false;
        const ru = self.bct_rep[u];
        const rv = self.bct_rep[v];
        if (self.bct_comp[ru] != self.bct_comp[rv]) return false;
        if (self.bct_comp[ru] != self.bct_comp[x]) return false;
        const d_uv = treeDist(&self.bct_up, self.bct_depth, ru, rv);
        const d_ux = treeDist(&self.bct_up, self.bct_depth, ru, x);
        const d_xv = treeDist(&self.bct_up, self.bct_depth, x, rv);
        return d_ux + d_xv == d_uv;
    }

    pub fn countCutVerticesOnPath(self: *const BlockCutAndBridgeTree, u: u32, v: u32) u32 {
        if (u == v) return if (self.is_cut[u]) 1 else 0;
        const ru = self.bct_rep[u];
        const rv = self.bct_rep[v];
        if (self.bct_comp[ru] != self.bct_comp[rv]) return 0xFFFF_FFFF;
        const anc = lca(&self.bct_up, self.bct_depth, ru, rv);
        // On BCT, cut vertices (id < n) and block nodes (id >= n) strictly alternate.
        // Count nodes with id < n along path ru -> anc -> rv.
        var cuts: u32 = 0;
        var cur = ru;
        while (cur != anc) {
            if (cur < self.n) cuts += 1;
            cur = self.bct_up[0][cur];
        }
        cur = rv;
        while (cur != anc) {
            if (cur < self.n) cuts += 1;
            cur = self.bct_up[0][cur];
        }
        if (anc < self.n) cuts += 1;
        return cuts;
    }
};

fn buildLcaForest(
    alloc: std.mem.Allocator,
    t: *const Graph,
    depth: []u32,
    comp: []u32,
    up: *[LOG_MAX][]u32,
) !void {
    const queue = try alloc.alloc(u32, t.n);
    var comp_id: u32 = 0;

    for (0..t.n) |root_usize| {
        const root: u32 = @intCast(root_usize);
        if (comp[root] != 0xFFFF_FFFF) continue;

        var qh: usize = 0;
        var qt: usize = 0;
        queue[qt] = root;
        qt += 1;
        comp[root] = comp_id;
        depth[root] = 0;
        up[0][root] = root;

        while (qh < qt) {
            const u = queue[qh];
            qh += 1;
            for (t.neighbors(u)) |adj| {
                const v = adj.to;
                if (comp[v] == 0xFFFF_FFFF) {
                    comp[v] = comp_id;
                    depth[v] = depth[u] + 1;
                    up[0][v] = u;
                    queue[qt] = v;
                    qt += 1;
                }
            }
        }
        comp_id += 1;
    }

    for (1..LOG_MAX) |k| {
        for (0..t.n) |v| {
            up[k][v] = up[k - 1][up[k - 1][v]];
        }
    }
}

fn lca(up: *const [LOG_MAX][]u32, depth: []const u32, a_in: u32, b_in: u32) u32 {
    var a = a_in;
    var b = b_in;
    if (depth[a] < depth[b]) {
        const tmp = a;
        a = b;
        b = tmp;
    }
    var diff = depth[a] - depth[b];
    var k: usize = 0;
    while (diff > 0) : (k += 1) {
        if ((diff & 1) != 0) a = up[k][a];
        diff >>= 1;
    }
    if (a == b) return a;
    var kk: usize = LOG_MAX;
    while (kk > 0) {
        kk -= 1;
        if (up[kk][a] != up[kk][b]) {
            a = up[kk][a];
            b = up[kk][b];
        }
    }
    return up[0][a];
}

fn treeDist(up: *const [LOG_MAX][]u32, depth: []const u32, a: u32, b: u32) u32 {
    const anc = lca(up, depth, a, b);
    return depth[a] + depth[b] - 2 * depth[anc];
}
