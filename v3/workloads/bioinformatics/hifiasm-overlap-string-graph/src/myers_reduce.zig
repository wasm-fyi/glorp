//! Eugene Myers (2005) linear-time transitive edge reduction algorithm for
//! fragment assembly string graphs, plus iterative short dead-end tip trimming.

const std = @import("std");
const sg = @import("string_graph.zig");

const Mark = enum(u8) {
    vacant = 0,
    inplay = 1,
    eliminated = 2,
};

pub const ReductionStats = struct {
    edges_before: u32,
    transitive_removed: u32,
    tips_trimmed: u32,
    edges_after: u32,
};

/// Execute Myers (2005) Algorithm 1 (Transitive Reduction) with overhang fuzz
/// tolerance `FUZZ`, preserving exact skew-symmetry across complement edges.
pub fn applyMyersTransitiveReduction(
    alloc: std.mem.Allocator,
    graph: *sg.StringGraph,
) !ReductionStats {
    const fuzz: u32 = 12;
    const n_v = graph.num_vertices;
    const edges_before = graph.countActiveEdges();

    var mark = try alloc.alloc(Mark, n_v);
    @memset(mark, .vacant);

    // Record (u, v) pairs marked transitive, then prune symmetrically
    var to_prune_u = std.ArrayList(u32).empty;
    var to_prune_v = std.ArrayList(u32).empty;

    for (0..n_v) |vi| {
        const v: u32 = @intCast(vi);
        if (!graph.active_vertex[v]) continue;

        const v_edges = graph.outSlice(v);
        if (v_edges.len < 2) continue;

        var longest: u32 = 0;
        for (v_edges) |e| {
            if (e.removed) continue;
            mark[e.to] = .inplay;
            if (e.hang_len > longest) longest = e.hang_len;
        }
        const limit = longest + fuzz;

        // Pass 1: For each INPLAY neighbor w (in ascending hang_len order),
        // scan w -> x while hang(v, w) + hang(w, x) <= longest + fuzz
        for (v_edges) |ew| {
            if (ew.removed) continue;
            const w = ew.to;
            if (mark[w] != .inplay) continue;

            for (graph.outSlice(w)) |ex| {
                if (ex.removed) continue;
                const total_hang: u32 = @as(u32, ew.hang_len) + @as(u32, ex.hang_len);
                if (total_hang > limit) break;
                if (mark[ex.to] == .inplay) {
                    mark[ex.to] = .eliminated;
                }
            }
        }

        // Pass 2: Myers' shortest-edge fuzz safeguard:
        // For each neighbor w of v, check its shortest outgoing edge (and any < fuzz)
        for (v_edges) |ew| {
            if (ew.removed) continue;
            const w = ew.to;
            const w_edges = graph.outSlice(w);
            var first_active = true;
            for (w_edges) |ex| {
                if (ex.removed) continue;
                if (ex.hang_len < fuzz or first_active) {
                    if (mark[ex.to] == .inplay) {
                        mark[ex.to] = .eliminated;
                    }
                    first_active = false;
                } else {
                    break;
                }
            }
        }

        // Collect all edges v -> w where w was marked ELIMINATED, and reset marks
        for (v_edges) |ew| {
            if (ew.removed) continue;
            if (mark[ew.to] == .eliminated) {
                try to_prune_u.append(alloc, v);
                try to_prune_v.append(alloc, ew.to);
            }
            mark[ew.to] = .vacant;
        }
    }

    var transitive_removed: u32 = 0;
    for (0..to_prune_u.items.len) |idx| {
        if (graph.removeEdgeSymmetric(to_prune_u.items[idx], to_prune_v.items[idx])) {
            transitive_removed += 2; // forward + skew-symmetric twin
        }
    }

    // Iterative dead-end tip trimming (removes sequencing-error spur tips of length <= 2)
    const tips_trimmed = trimShortTips(graph, 2);
    const edges_after = graph.countActiveEdges();

    return .{
        .edges_before = edges_before,
        .transitive_removed = transitive_removed,
        .tips_trimmed = tips_trimmed,
        .edges_after = edges_after,
    };
}

/// Prune short dead-end spur tips branching off higher-degree junctions (hifiasm tip cleaning).
fn trimShortTips(graph: *sg.StringGraph, max_tip_hops: u32) u32 {
    var total_trimmed: u32 = 0;
    var pass: u32 = 0;
    while (pass < 4) : (pass += 1) {
        var changed = false;
        for (0..graph.num_vertices) |vi| {
            const tip: u32 = @intCast(vi);
            if (!graph.active_vertex[tip]) continue;
            // A forward dead-end tip has outDegree == 0 and inDegree == 1
            if (graph.outDegree(tip) != 0 or graph.inDegree(tip) != 1) continue;

            // Walk backward (via twin's forward edges!) up to max_tip_hops to see if it branches from a junction
            var cur = tip;
            var hops: u32 = 0;
            var path_v: [4]u32 = undefined;
            var path_parent: [4]u32 = undefined;
            var hit_junction = false;

            while (hops < max_tip_hops) {
                const t_cur = sg.StringGraph.twin(cur);
                var parent_twin: u32 = std.math.maxInt(u32);
                for (graph.outSlice(t_cur)) |e| {
                    if (!e.removed) {
                        parent_twin = e.to;
                        break;
                    }
                }
                if (parent_twin == std.math.maxInt(u32)) break;
                const parent = sg.StringGraph.twin(parent_twin);
                path_v[hops] = cur;
                path_parent[hops] = parent;
                hops += 1;

                if (graph.outDegree(parent) >= 2) {
                    hit_junction = true;
                    break;
                }
                if (graph.inDegree(parent) != 1) break;
                cur = parent;
            }

            if (hit_junction) {
                for (0..hops) |h| {
                    if (graph.removeEdgeSymmetric(path_parent[h], path_v[h])) {
                        total_trimmed += 1;
                        changed = true;
                    }
                }
            }
        }
        if (!changed) break;
    }
    return total_trimmed;
}
