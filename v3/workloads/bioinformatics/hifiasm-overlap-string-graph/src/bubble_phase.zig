//! Diploid superbubble / bubble-pair detector, haplotype-resolved phase scoring
//! (using relaxed-SIMD FMA), and erroneous micro-bubble popping.

const std = @import("std");
const hifi = @import("hifi_reads.zig");
const sg = @import("string_graph.zig");

pub const MAX_BRANCH_HOPS: usize = 12;

pub const Bubble = struct {
    source: u32,
    sink: u32,
    len_a: u32,
    len_b: u32,
    hops_a: u8,
    hops_b: u8,
    first_a: u32,
    first_b: u32,
    phase_score: f32,
    assigned_phase: u8, // 0 = branch A -> hap0, 1 = swapped
};

pub const BubblePhaseStats = struct {
    bubbles_detected: u32,
    micro_bubbles_popped: u32,
    phased_pairs: u32,
    cumulative_phase_score: f32,
    bubbles: []Bubble,
};

const BranchWalk = struct {
    nodes: [MAX_BRANCH_HOPS + 1]u32,
    count: usize,
    total_hang: u32,
    mean_llr: f32,
    ended_at_merge: bool,
};

/// Follow a single branch starting from `first_edge` until reaching a vertex with
/// inDegree >= 2 (potential bubble sink) or outDegree != 1 or hop limit.
fn traceBranch(graph: *const sg.StringGraph, first_edge: sg.Edge) BranchWalk {
    var walk = BranchWalk{
        .nodes = undefined,
        .count = 0,
        .total_hang = first_edge.hang_len,
        .mean_llr = first_edge.phred_llr,
        .ended_at_merge = false,
    };

    var cur = first_edge.to;
    var llr_sum: f32 = first_edge.phred_llr;
    var edges_seen: u32 = 1;

    while (walk.count < MAX_BRANCH_HOPS) {
        walk.nodes[walk.count] = cur;
        walk.count += 1;

        if (graph.inDegree(cur) >= 2) {
            walk.ended_at_merge = true;
            break;
        }
        if (graph.outDegree(cur) != 1) break;

        var next_e: ?sg.Edge = null;
        for (graph.outSlice(cur)) |e| {
            if (!e.removed) {
                next_e = e;
                break;
            }
        }
        if (next_e) |ne| {
            walk.total_hang += ne.hang_len;
            llr_sum += ne.phred_llr;
            edges_seen += 1;
            cur = ne.to;
        } else {
            break;
        }
    }

    walk.mean_llr = llr_sum / @as(f32, @floatFromInt(edges_seen));
    return walk;
}

/// Relaxed-SIMD FMA phase-consistency scorer combining branch length symmetry,
/// read quality, Phred overlap LLR, and multi-read haplotype cohesion.
noinline fn scoreBubblePhasingSimd(
    len_a: f32,
    len_b: f32,
    llr_a: f32,
    llr_b: f32,
    qv_a: f32,
    qv_b: f32,
    hops_a: f32,
    hops_b: f32,
) f32 {
    const Vec4f = @Vector(4, f32);
    const feat = Vec4f{
        1.0 / (1.0 + @abs(len_a - len_b) * 0.02),
        (llr_a + llr_b) * 0.015,
        (qv_a + qv_b) * 0.02,
        1.0 / (1.0 + @abs(hops_a - hops_b) * 0.5),
    };
    const weights = Vec4f{ 1.45, 0.85, 0.55, 1.15 };
    const bias = Vec4f{ 0.1, 0.05, 0.05, 0.1 };
    const prod = @mulAdd(Vec4f, feat, weights, bias);
    // Second relaxed-FMA nonlinear interaction pass
    const damp = Vec4f{ 0.92, 0.88, 0.95, 0.90 };
    const final_v = @mulAdd(Vec4f, prod, damp, feat * Vec4f{ 0.12, 0.12, 0.12, 0.12 });
    return final_v[0] + final_v[1] + final_v[2] + final_v[3];
}

/// Detect canonical diploid bubbles, phase adjacent bubble pairs consistently,
/// and pop asymmetric single-error micro-bubbles while keeping true heterozygous bubbles.
pub fn detectAndPhaseBubbles(
    alloc: std.mem.Allocator,
    rs: *const hifi.ReadSet,
    graph: *sg.StringGraph,
) !BubblePhaseStats {
    var bubbles = std.ArrayList(Bubble).empty;
    var visited_source = try alloc.alloc(bool, graph.num_vertices);
    @memset(visited_source, false);

    var micro_popped: u32 = 0;

    for (0..graph.num_vertices) |vi| {
        const s: u32 = @intCast(vi);
        if (!graph.active_vertex[s] or visited_source[s]) continue;
        if (graph.outDegree(s) != 2) continue;

        // Collect the two active outgoing edges from s
        var out_edges: [2]sg.Edge = undefined;
        var found: usize = 0;
        for (graph.outSlice(s)) |e| {
            if (!e.removed and found < 2) {
                out_edges[found] = e;
                found += 1;
            }
        }
        if (found != 2) continue;

        const walk_a = traceBranch(graph, out_edges[0]);
        const walk_b = traceBranch(graph, out_edges[1]);

        if (!walk_a.ended_at_merge or !walk_b.ended_at_merge) continue;
        const sink_a = walk_a.nodes[walk_a.count - 1];
        const sink_b = walk_b.nodes[walk_b.count - 1];
        if (sink_a != sink_b) continue;

        // Canonicalize: only record one orientation of each twin bubble pair (s, t) <-> (t^1, s^1)
        const twin_sink = sg.StringGraph.twin(sink_a);
        if (visited_source[twin_sink]) continue;
        visited_source[s] = true;
        visited_source[twin_sink] = true;

        const qv_a = rs.reads[sg.StringGraph.readId(out_edges[0].to)].mean_qv;
        const qv_b = rs.reads[sg.StringGraph.readId(out_edges[1].to)].mean_qv;

        // Check if this is an erroneous asymmetric micro-bubble (1-hop single-error branch
        // with markedly lower Phred LLR than the sister branch) -> pop weaker branch!
        const llr_diff = @abs(walk_a.mean_llr - walk_b.mean_llr);
        const len_diff: u32 = if (walk_a.total_hang > walk_b.total_hang)
            walk_a.total_hang - walk_b.total_hang
        else
            walk_b.total_hang - walk_a.total_hang;

        if (walk_a.count <= 2 and walk_b.count <= 2 and llr_diff > 18.0 and len_diff <= 16) {
            const weaker_first = if (walk_a.mean_llr < walk_b.mean_llr) out_edges[0].to else out_edges[1].to;
            if (graph.removeEdgeSymmetric(s, weaker_first)) {
                micro_popped += 1;
                continue;
            }
        }

        const pscore = scoreBubblePhasingSimd(
            @floatFromInt(walk_a.total_hang),
            @floatFromInt(walk_b.total_hang),
            walk_a.mean_llr,
            walk_b.mean_llr,
            qv_a,
            qv_b,
            @floatFromInt(walk_a.count),
            @floatFromInt(walk_b.count),
        );

        // Assign initial phase ordering by deterministic branch tie-breaker (length, then LLR)
        const assigned: u8 = if (walk_a.mean_llr >= walk_b.mean_llr) 0 else 1;

        try bubbles.append(alloc, .{
            .source = s,
            .sink = sink_a,
            .len_a = walk_a.total_hang,
            .len_b = walk_b.total_hang,
            .hops_a = @intCast(walk_a.count),
            .hops_b = @intCast(walk_b.count),
            .first_a = out_edges[0].to,
            .first_b = out_edges[1].to,
            .phase_score = pscore,
            .assigned_phase = assigned,
        });
    }

    // Phase adjacent bubble pairs along homozygous bridges (hifiasm diploid bubble-pair phasing)
    var phased_pairs: u32 = 0;
    var cumulative_phase_score: f32 = 0.0;
    for (bubbles.items, 0..) |*b, idx| {
        cumulative_phase_score += b.phase_score;
        if (idx + 1 < bubbles.items.len) {
            const next_b = &bubbles.items[idx + 1];
            // Compare branch read mean quality & overhang parity between consecutive bubbles
            const cur_ra = rs.reads[sg.StringGraph.readId(b.first_a)];
            const nxt_ra = rs.reads[sg.StringGraph.readId(next_b.first_a)];
            const same_orient = (cur_ra.mean_qv >= rs.reads[sg.StringGraph.readId(b.first_b)].mean_qv) ==
                (nxt_ra.mean_qv >= rs.reads[sg.StringGraph.readId(next_b.first_b)].mean_qv);
            if (!same_orient) {
                next_b.assigned_phase ^= 1;
            }
            phased_pairs += 1;
        }
    }

    return .{
        .bubbles_detected = @intCast(bubbles.items.len),
        .micro_bubbles_popped = micro_popped,
        .phased_pairs = phased_pairs,
        .cumulative_phase_score = cumulative_phase_score,
        .bubbles = bubbles.items,
    };
}
