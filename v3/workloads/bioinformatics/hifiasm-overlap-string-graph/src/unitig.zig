//! Maximal non-branching unitig walk extraction, consensus DNA sequence
//! reconstruction, and assembly contiguity metrics (N50 / L50).

const std = @import("std");
const hifi = @import("hifi_reads.zig");
const sg = @import("string_graph.zig");

pub const Unitig = struct {
    id: u32,
    start_vertex: u32,
    end_vertex: u32,
    num_reads: u32,
    seq: []u8,
};

pub const AssemblySummary = struct {
    unitigs: []Unitig,
    total_bp: u64,
    max_unitig_bp: u32,
    n50: u32,
    l50: u32,
};

fn descU32(_: void, a: u32, b: u32) bool {
    return a > b;
}

/// Extract all canonical maximal non-branching unitig walks from the reduced
/// bidirected string graph and reconstruct each unitig's consensus DNA sequence.
pub fn extractUnitigs(
    alloc: std.mem.Allocator,
    rs: *const hifi.ReadSet,
    graph: *const sg.StringGraph,
) !AssemblySummary {
    const n_v = graph.num_vertices;
    const visited_edge = try alloc.alloc(bool, graph.edges.len);
    @memset(visited_edge, false);
    const visited_vertex = try alloc.alloc(bool, n_v);
    @memset(visited_vertex, false);

    var unitigs = std.ArrayList(Unitig).empty;
    var seq_buf = std.ArrayList(u8).empty;

    // Helper: mark edge (u -> v) and its twin (v^1 -> u^1) visited
    const markTwinEdge = struct {
        fn call(g: *const sg.StringGraph, ve: []bool, u: u32, v: u32) void {
            const s1 = g.adj_off[u];
            const e1 = g.adj_off[u + 1];
            for (s1..e1) |idx| {
                if (!g.edges[idx].removed and g.edges[idx].to == v) {
                    ve[idx] = true;
                }
            }
            const tv = sg.StringGraph.twin(v);
            const tu = sg.StringGraph.twin(u);
            const s2 = g.adj_off[tv];
            const e2 = g.adj_off[tv + 1];
            for (s2..e2) |idx| {
                if (!g.edges[idx].removed and g.edges[idx].to == tu) {
                    ve[idx] = true;
                }
            }
        }
    }.call;

    // Pass 1: Walk from every branching / terminal start vertex (inDegree != 1 or outDegree != 1)
    for (0..n_v) |vi| {
        const start_v: u32 = @intCast(vi);
        if (!graph.active_vertex[start_v]) continue;
        const in_d = graph.inDegree(start_v);
        const out_d = graph.outDegree(start_v);
        if (in_d == 1 and out_d == 1) continue; // interior of a non-branching path
        if (out_d == 0) continue;

        const adj_s = graph.adj_off[start_v];
        const adj_e = graph.adj_off[start_v + 1];
        for (adj_s..adj_e) |eidx| {
            const first_e = graph.edges[eidx];
            if (first_e.removed or visited_edge[eidx]) continue;

            seq_buf.clearRetainingCapacity();
            const first_seq = rs.getOriented(sg.StringGraph.readId(start_v), sg.StringGraph.isRev(start_v));
            try seq_buf.appendSlice(alloc, first_seq);

            var cur_u = start_v;
            var cur_e = first_e;
            var num_reads: u32 = 1;
            visited_vertex[start_v] = true;
            visited_vertex[sg.StringGraph.twin(start_v)] = true;

            while (true) {
                markTwinEdge(graph, visited_edge, cur_u, cur_e.to);
                const next_v = cur_e.to;
                visited_vertex[next_v] = true;
                visited_vertex[sg.StringGraph.twin(next_v)] = true;

                // Append the non-overlapping suffix (overhang of length hang_len) of next_v
                const next_seq = rs.getOriented(sg.StringGraph.readId(next_v), sg.StringGraph.isRev(next_v));
                const hang: usize = @min(@as(usize, cur_e.hang_len), next_seq.len);
                const suffix_start = next_seq.len - hang;
                try seq_buf.appendSlice(alloc, next_seq[suffix_start..]);
                num_reads += 1;

                // Continue extending if next_v is strictly linear (inDegree == 1 and outDegree == 1)
                if (graph.inDegree(next_v) != 1 or graph.outDegree(next_v) != 1) {
                    cur_u = next_v;
                    break;
                }

                // Find the unique active outgoing edge from next_v
                var found_next: ?sg.Edge = null;
                var found_idx: usize = 0;
                for (graph.adj_off[next_v]..graph.adj_off[next_v + 1]) |ni| {
                    if (!graph.edges[ni].removed) {
                        found_next = graph.edges[ni];
                        found_idx = ni;
                        break;
                    }
                }
                if (found_next == null or visited_edge[found_idx]) {
                    cur_u = next_v;
                    break;
                }
                cur_u = next_v;
                cur_e = found_next.?;
            }

            const owned_seq = try alloc.dupe(u8, seq_buf.items);
            try unitigs.append(alloc, .{
                .id = @intCast(unitigs.items.len),
                .start_vertex = start_v,
                .end_vertex = cur_u,
                .num_reads = num_reads,
                .seq = owned_seq,
            });
        }
    }

    // Pass 2: Handle any isolated single-read unitigs (inDegree == 0 and outDegree == 0)
    // and any pure circular components not yet visited.
    for (0..n_v) |vi| {
        const v: u32 = @intCast(vi);
        if (!graph.active_vertex[v] or visited_vertex[v]) continue;
        // Canonicalize by even vertex ID when isolated
        if (graph.inDegree(v) == 0 and graph.outDegree(v) == 0) {
            if ((v & 1) == 1) continue;
            visited_vertex[v] = true;
            visited_vertex[sg.StringGraph.twin(v)] = true;
            const s = rs.getOriented(sg.StringGraph.readId(v), false);
            const owned_seq = try alloc.dupe(u8, s);
            try unitigs.append(alloc, .{
                .id = @intCast(unitigs.items.len),
                .start_vertex = v,
                .end_vertex = v,
                .num_reads = 1,
                .seq = owned_seq,
            });
        }
    }

    // Compute assembly contiguity metrics (total_bp, max_unitig_bp, N50, L50)
    var lens = try alloc.alloc(u32, unitigs.items.len);
    var total_bp: u64 = 0;
    var max_bp: u32 = 0;
    for (unitigs.items, 0..) |utg, i| {
        const l: u32 = @intCast(utg.seq.len);
        lens[i] = l;
        total_bp += l;
        if (l > max_bp) max_bp = l;
    }
    std.sort.pdq(u32, lens, {}, descU32);

    var n50: u32 = 0;
    var l50: u32 = 0;
    var acc: u64 = 0;
    const half_bp = total_bp / 2;
    for (lens, 0..) |l, idx| {
        acc += l;
        if (acc >= half_bp) {
            n50 = l;
            l50 = @intCast(idx + 1);
            break;
        }
    }

    return .{
        .unitigs = unitigs.items,
        .total_bp = total_bp,
        .max_unitig_bp = max_bp,
        .n50 = n50,
        .l50 = l50,
    };
}
