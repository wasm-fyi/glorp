const std = @import("std");
const graph = @import("graph.zig");
const WeightedGraph = graph.WeightedGraph;

/// 1. LFR-style heterogeneous planted-community network with skewed cluster sizes.
pub fn genLfrCommunityGraph(n: usize, seed: u64, alloc: std.mem.Allocator) WeightedGraph {
    var rng = std.Random.SplitMix64.init(seed);

    // Assign nodes to 16 variable-size planted communities
    const num_comms: usize = 16;
    var comm_of = alloc.alloc(usize, n) catch unreachable;
    var c_start: [17]usize = undefined;
    c_start[0] = 0;
    var cursor: usize = 0;
    for (0..num_comms) |c| {
        const rem_nodes = n - cursor;
        const rem_c = num_comms - c;
        const sz = if (rem_c == 1)
            rem_nodes
        else
            @min(rem_nodes - (rem_c - 1) * 16, 32 + @as(usize, @intCast(rng.next() % 56)));
        for (cursor..cursor + sz) |u| comm_of[u] = c;
        cursor += sz;
        c_start[c + 1] = cursor;
    }

    const max_e = n * 16;
    var u_list = alloc.alloc(u32, max_e) catch unreachable;
    var v_list = alloc.alloc(u32, max_e) catch unreachable;
    var w_list = alloc.alloc(f64, max_e) catch unreachable;
    var m: usize = 0;

    for (0..n) |u| {
        const c = comm_of[u];
        const cs = c_start[c];
        const clen = c_start[c + 1] - cs;
        // Connect sequentially inside community to guarantee baseline connectivity
        const nxt = cs + ((u - cs + 1) % clen);
        if (u < nxt) {
            u_list[m] = @intCast(u);
            v_list[m] = @intCast(nxt);
            w_list[m] = 1.5;
            m += 1;
        }
        // Intra-community ties
        const intra_deg: usize = 4 + @as(usize, @intCast(rng.next() % 5));
        for (0..intra_deg) |_| {
            const v = cs + @as(usize, @intCast(rng.next() % clen));
            if (u < v and m < max_e) {
                u_list[m] = @intCast(u);
                v_list[m] = @intCast(v);
                w_list[m] = 1.0 + 0.25 * @as(f64, @floatFromInt(rng.next() % 4));
                m += 1;
            }
        }
        // Inter-community noisy mixing edges (~18%)
        const inter_deg: usize = 1 + @as(usize, @intCast(rng.next() % 2));
        for (0..inter_deg) |_| {
            const v = @as(usize, @intCast(rng.next() % n));
            if (comm_of[v] != c and u < v and m < max_e) {
                u_list[m] = @intCast(u);
                v_list[m] = @intCast(v);
                w_list[m] = 0.6 + 0.2 * @as(f64, @floatFromInt(rng.next() % 3));
                m += 1;
            }
        }
    }

    return WeightedGraph.fromUndirectedEdges(n, u_list[0..m], v_list[0..m], w_list[0..m], alloc);
}

/// 2. Disconnected-community trap graph (Traag-Waltman-van Eck Fig. 1 pattern):
/// Dense cliques paired via a central bridge node that Louvain tends to move away,
/// leaving disconnected halves unless Leiden's refinement phase splits them.
pub fn genDisconnectedTrapGraph(blocks: usize, seed: u64, alloc: std.mem.Allocator) WeightedGraph {
    var rng = std.Random.SplitMix64.init(seed);
    // Each unit has two sub-cliques of 10 nodes + 1 bridge node + 1 heavy anchor = 22 nodes
    const unit_sz: usize = 22;
    const n = blocks * unit_sz;
    const max_e = n * 20;
    var u_list = alloc.alloc(u32, max_e) catch unreachable;
    var v_list = alloc.alloc(u32, max_e) catch unreachable;
    var w_list = alloc.alloc(f64, max_e) catch unreachable;
    var m: usize = 0;

    for (0..blocks) |b| {
        const base = b * unit_sz;
        const left = base; // 0..10
        const right = base + 10; // 10..20
        const bridge = base + 20;
        const anchor = base + 21;

        // Dense left clique
        for (0..10) |i| {
            for (i + 1..10) |j| {
                u_list[m] = @intCast(left + i);
                v_list[m] = @intCast(left + j);
                w_list[m] = 1.0;
                m += 1;
            }
        }
        // Dense right clique
        for (0..10) |i| {
            for (i + 1..10) |j| {
                u_list[m] = @intCast(right + i);
                v_list[m] = @intCast(right + j);
                w_list[m] = 1.0;
                m += 1;
            }
        }
        // Bridge node connects left[0..3] and right[0..3]
        for (0..3) |i| {
            u_list[m] = @intCast(bridge);
            v_list[m] = @intCast(left + i);
            w_list[m] = 1.2;
            m += 1;
            u_list[m] = @intCast(bridge);
            v_list[m] = @intCast(right + i);
            w_list[m] = 1.2;
            m += 1;
        }
        // Strong link from bridge to anchor & next unit's anchor to tempt bridge migration
        u_list[m] = @intCast(bridge);
        v_list[m] = @intCast(anchor);
        w_list[m] = 4.5;
        m += 1;

        const next_base = ((b + 1) % blocks) * unit_sz;
        u_list[m] = @intCast(anchor);
        v_list[m] = @intCast(next_base + 21);
        w_list[m] = 3.0 + 0.1 * @as(f64, @floatFromInt(rng.next() % 5));
        m += 1;

        // Weak noise edge between neighboring units
        u_list[m] = @intCast(right + 5);
        v_list[m] = @intCast(next_base + 4);
        w_list[m] = 0.4;
        m += 1;
    }

    return WeightedGraph.fromUndirectedEdges(n, u_list[0..m], v_list[0..m], w_list[0..m], alloc);
}

/// 3. Hierarchical ring-of-cliques inside macro-superclusters (multi-level resolution test).
pub fn genHierarchicalRingOfCliques(macro_groups: usize, cliques_per_macro: usize, clique_sz: usize, seed: u64, alloc: std.mem.Allocator) WeightedGraph {
    var rng = std.Random.SplitMix64.init(seed);
    const total_cliques = macro_groups * cliques_per_macro;
    const n = total_cliques * clique_sz;
    const max_e = n * 24;
    var u_list = alloc.alloc(u32, max_e) catch unreachable;
    var v_list = alloc.alloc(u32, max_e) catch unreachable;
    var w_list = alloc.alloc(f64, max_e) catch unreachable;
    var m: usize = 0;

    for (0..total_cliques) |c| {
        const base = c * clique_sz;
        for (0..clique_sz) |i| {
            for (i + 1..clique_sz) |j| {
                if ((rng.next() % 10) < 8 or i + 1 == j) {
                    u_list[m] = @intCast(base + i);
                    v_list[m] = @intCast(base + j);
                    w_list[m] = 2.0;
                    m += 1;
                }
            }
        }
        // Connect cliques within the same macro-group moderately (10 edges of weight 2.5)
        const mg = c / cliques_per_macro;
        const idx_in_mg = c % cliques_per_macro;
        const next_in_mg = mg * cliques_per_macro + ((idx_in_mg + 1) % cliques_per_macro);
        for (0..10) |k| {
            u_list[m] = @intCast(base + (k % clique_sz));
            v_list[m] = @intCast(next_in_mg * clique_sz + ((k * 3) % clique_sz));
            w_list[m] = 2.5;
            m += 1;
        }
        // Weak link to next macro-group
        if (idx_in_mg == 0) {
            const next_mg = ((mg + 1) % macro_groups) * cliques_per_macro;
            u_list[m] = @intCast(base + clique_sz - 1);
            v_list[m] = @intCast(next_mg * clique_sz);
            w_list[m] = 0.5;
            m += 1;
        }
    }

    return WeightedGraph.fromUndirectedEdges(n, u_list[0..m], v_list[0..m], w_list[0..m], alloc);
}
