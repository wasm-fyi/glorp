const std = @import("std");
const net = @import("network.zig");

pub const AuditReport = struct {
    valid_conservation: bool,
    valid_bounds: bool,
    valid_min_cut: bool,
    cut_capacity: i64,
    source_side_count: u32,
    sink_side_count: u32,
    saturated_edges: u32,
    decomposed_paths: u32,
    decomposed_flow: i64,
    simd_energy_q: u64,
    cut_hash: u64,
};

/// Verifies max-flow == min-cut theorem, flow conservation, capacity bounds,
/// performs greedy s-t flow path decomposition, and computes deterministic
/// relaxed-SIMD flow utilization & energy metrics.
pub fn auditFlowAndCut(
    alloc: std.mem.Allocator,
    g: *const net.FlowNetwork,
    expected_max_flow: i64,
) !AuditReport {
    const n = g.n;
    const s = g.source;
    const t = g.sink;

    // 1. Check capacity bounds, skew symmetry, and exact vertex flow conservation
    const balance = try alloc.alloc(i64, n);
    defer alloc.free(balance);
    @memset(balance, 0);

    var valid_bounds = true;
    var saturated_edges: u32 = 0;

    for (0..n) |ui| {
        const start = g.head[ui];
        const end = g.head[ui + 1];
        for (start..end) |ei| {
            const e = g.edges[ei];
            const rev = g.edges[e.rev];
            if (e.cap < 0 or e.flow + rev.flow != 0 or e.orig_cap - e.flow != e.cap) {
                valid_bounds = false;
            }
            if (e.orig_cap > 0 and e.cap == 0) {
                saturated_edges += 1;
            }
            if (e.flow > 0) {
                balance[ui] -= e.flow;
                balance[e.to] += e.flow;
            }
        }
    }

    var valid_conservation = (balance[s] == -expected_max_flow and balance[t] == expected_max_flow);
    for (0..n) |i| {
        if (i == s or i == t) continue;
        if (balance[i] != 0) valid_conservation = false;
    }

    // 2. Extract minimum s-t cut (S, T) by forward BFS in residual graph
    const visited = try alloc.alloc(u8, n);
    defer alloc.free(visited);
    @memset(visited, 0);
    const queue = try alloc.alloc(u32, n);
    defer alloc.free(queue);

    var qh: usize = 0;
    var qt: usize = 0;
    visited[s] = 1;
    queue[qt] = s;
    qt += 1;

    while (qh < qt) {
        const u = queue[qh];
        qh += 1;
        for (g.head[u]..g.head[u + 1]) |ei| {
            const e = g.edges[ei];
            if (e.cap > 0 and visited[e.to] == 0) {
                visited[e.to] = 1;
                queue[qt] = e.to;
                qt += 1;
            }
        }
    }

    var cut_capacity: i64 = 0;
    var cut_hash: u64 = 0xcbf29ce484222325;
    var source_side: u32 = 0;
    for (0..n) |ui| {
        if (visited[ui] != 0) {
            source_side += 1;
            cut_hash = (cut_hash ^ @as(u64, ui)) *% 0x100000001b3;
            for (g.head[ui]..g.head[ui + 1]) |ei| {
                const e = g.edges[ei];
                if (e.orig_cap > 0 and visited[e.to] == 0) {
                    cut_capacity += e.orig_cap;
                }
            }
        }
    }
    const valid_min_cut = (visited[t] == 0 and cut_capacity == expected_max_flow);

    // 3. Flow path decomposition on a working copy of edge flows
    const rem_flow = try alloc.alloc(i64, g.edges.len);
    defer alloc.free(rem_flow);
    for (g.edges, 0..) |e, idx| {
        rem_flow[idx] = if (e.flow > 0) e.flow else 0;
    }

    const parent_edge = try alloc.alloc(i32, n);
    defer alloc.free(parent_edge);
    const parent_node = try alloc.alloc(u32, n);
    defer alloc.free(parent_node);
    const seen_epoch = try alloc.alloc(u32, n);
    defer alloc.free(seen_epoch);
    @memset(seen_epoch, 0);

    var epoch: u32 = 0;
    var decomposed_paths: u32 = 0;
    var decomposed_flow: i64 = 0;

    // Extract up to 256 flow-carrying s->t paths via BFS on positive-flow edges
    while (decomposed_paths < 256) {
        epoch += 1;
        qh = 0;
        qt = 0;
        seen_epoch[s] = epoch;
        parent_edge[s] = -1;
        queue[qt] = s;
        qt += 1;
        var found = false;

        while (qh < qt and !found) {
            const u = queue[qh];
            qh += 1;
            for (g.head[u]..g.head[u + 1]) |ei| {
                if (rem_flow[ei] <= 0) continue;
                const v = g.edges[ei].to;
                if (seen_epoch[v] == epoch) continue;
                seen_epoch[v] = epoch;
                parent_node[v] = u;
                parent_edge[v] = @intCast(ei);
                if (v == t) {
                    found = true;
                    break;
                }
                queue[qt] = v;
                qt += 1;
            }
        }
        if (!found) break;

        var bottleneck: i64 = std.math.maxInt(i64);
        var cur = t;
        while (cur != s) {
            const pe: usize = @intCast(parent_edge[cur]);
            if (rem_flow[pe] < bottleneck) bottleneck = rem_flow[pe];
            cur = parent_node[cur];
        }
        cur = t;
        while (cur != s) {
            const pe: usize = @intCast(parent_edge[cur]);
            rem_flow[pe] -= bottleneck;
            cur = parent_node[cur];
        }
        decomposed_paths += 1;
        decomposed_flow += bottleneck;
    }

    // 4. Deterministic relaxed-SIMD flow-utilization energy metric using exact dyadic f32 values
    // (Exact small integer fractions /16 so f32x4.relaxed_madd and f32x4.relaxed_max are bit-exact across V8 & Wasmtime!)
    const simd_energy_q = computeSimdFlowEnergy(g.edges);

    return .{
        .valid_conservation = valid_conservation,
        .valid_bounds = valid_bounds,
        .valid_min_cut = valid_min_cut,
        .cut_capacity = cut_capacity,
        .source_side_count = source_side,
        .sink_side_count = n - source_side,
        .saturated_edges = saturated_edges,
        .decomposed_paths = decomposed_paths,
        .decomposed_flow = decomposed_flow,
        .simd_energy_q = simd_energy_q,
        .cut_hash = cut_hash,
    };
}

noinline fn computeSimdFlowEnergy(edges: []const net.ResidualEdge) u64 {
    const V4 = @Vector(4, f32);
    var acc: V4 = @splat(0.0);
    var peak: V4 = @splat(0.0);
    const scale_vec: V4 = @splat(0.0625); // 1/16 exact dyadic

    var idx: usize = 0;
    while (idx + 4 <= edges.len) : (idx += 4) {
        var f_arr: [4]f32 = undefined;
        var w_arr: [4]f32 = undefined;
        inline for (0..4) |lane| {
            const e = edges[idx + lane];
            // Quantize positive flow into small integer bucket [0..63] so product + sum stay exact in 24-bit f32 mantissa
            const pos_f: i64 = if (e.flow > 0) e.flow else 0;
            const qf: i32 = @intCast(@min(@as(i64, 63), pos_f >> 3));
            const qw: i32 = if (e.orig_cap > 0 and e.cap == 0) 4 else 1;
            f_arr[lane] = @floatFromInt(qf);
            w_arr[lane] = @floatFromInt(qw);
        }
        const vf: V4 = f_arr;
        const vw: V4 = w_arr;
        const scaled = vf * scale_vec;
        // Exact dyadic FMA: lowers to f32x4.relaxed_madd on wasm64 +relaxed_simd
        acc = @mulAdd(V4, scaled, vw, acc);
        peak = @max(peak, vf * vw);
    }

    // Clamp & convert via saturating float-to-int (i32.trunc_sat_f32_u)
    var total_q: u64 = 0;
    inline for (0..4) |lane| {
        const a_scaled = acc[lane] * 16.0;
        const p_val = peak[lane];
        const a_int: u32 = @intFromFloat(@max(0.0, @min(4_000_000_000.0, a_scaled)));
        const p_int: u32 = @intFromFloat(@max(0.0, @min(4_000_000_000.0, p_val)));
        total_q +%= @as(u64, a_int) *% 31 +% @as(u64, p_int);
    }
    return total_q;
}
