const std = @import("std");

pub const Edge = struct {
    from: u32,
    to: u32,
    cost: i64,
    label: u32,
};

pub const Lattice = struct {
    n_nodes: u32,
    source: u32,
    sink: u32,
    edges: []Edge,
    /// Outgoing CSR per node
    out_head: []u32,
    out_edges: []u32,
    /// Incoming CSR per node (for reverse Dijkstra)
    in_head: []u32,
    in_edges: []u32,
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

/// Vectorized acoustic + LM frame scoring using @Vector(4, i32) SIMD
fn computeArcCost(frame: u32, phone_a: u32, phone_b: u32, rng: *u64) i64 {
    const r = splitmix64(rng);
    const va: @Vector(4, i32) = .{
        @intCast((frame * 17 + phone_a * 31) & 0xFF),
        @intCast((phone_b * 43 + 7) & 0xFF),
        @intCast(r & 0x7F),
        @intCast((r >> 8) & 0x7F),
    };
    const weights: @Vector(4, i32) = .{ 3, 5, 7, 4 };
    const prod = va * weights;
    const sum: i64 = @as(i64, prod[0]) + @as(i64, prod[1]) + @as(i64, prod[2]) + @as(i64, prod[3]);
    return 10 + @mod(sum, 950);
}

pub fn buildRecognitionLattice(
    alloc: std.mem.Allocator,
    n_frames: u32,
    beam_width: u32,
    seed: u64,
) !Lattice {
    var rng = seed;
    const n_nodes: u32 = 2 + n_frames * beam_width;
    const source: u32 = 0;
    const sink: u32 = n_nodes - 1;

    var edge_list: std.ArrayList(Edge) = .empty;
    try edge_list.ensureTotalCapacity(alloc, n_frames * beam_width * 5);

    var label_id: u32 = 1;
    // Source -> frame 0 states
    for (0..beam_width) |b| {
        const dst: u32 = 1 + @as(u32, @intCast(b));
        try edge_list.append(alloc, .{
            .from = source,
            .to = dst,
            .cost = computeArcCost(0, 0, @intCast(b), &rng),
            .label = label_id,
        });
        label_id += 1;
    }

    // Frame-to-frame transitions (1-step phoneme arcs + 2-step skip/word-level arcs)
    for (0..n_frames - 1) |f| {
        const f_u: u32 = @intCast(f);
        for (0..beam_width) |b1| {
            const u: u32 = 1 + f_u * beam_width + @as(u32, @intCast(b1));
            // Connect to 3..4 hypotheses in next frame
            const fanout: u32 = @min(beam_width, 4);
            for (0..fanout) |off| {
                const b2: u32 = (@as(u32, @intCast(b1)) + @as(u32, @intCast(off)) + @as(u32, @intCast(splitmix64(&rng) % 2))) % beam_width;
                const v: u32 = 1 + (f_u + 1) * beam_width + b2;
                try edge_list.append(alloc, .{
                    .from = u,
                    .to = v,
                    .cost = computeArcCost(f_u + 1, @intCast(b1), b2, &rng),
                    .label = label_id,
                });
                label_id += 1;
            }
            // Occasional 2-frame multi-phone word shortcut arc
            if (f + 2 < n_frames and (b1 % 2 == 0)) {
                const b2: u32 = (@as(u32, @intCast(b1)) + 1) % beam_width;
                const v2: u32 = 1 + (f_u + 2) * beam_width + b2;
                try edge_list.append(alloc, .{
                    .from = u,
                    .to = v2,
                    .cost = computeArcCost(f_u + 2, @intCast(b1), b2, &rng) + 120,
                    .label = label_id,
                });
                label_id += 1;
            }
        }
    }

    // Final frame -> sink
    const last_f: u32 = n_frames - 1;
    for (0..beam_width) |b| {
        const u: u32 = 1 + last_f * beam_width + @as(u32, @intCast(b));
        try edge_list.append(alloc, .{
            .from = u,
            .to = sink,
            .cost = computeArcCost(n_frames, @intCast(b), 0, &rng),
            .label = label_id,
        });
        label_id += 1;
    }

    const edges = try edge_list.toOwnedSlice(alloc);
    const out_cnt = try alloc.alloc(u32, n_nodes);
    const in_cnt = try alloc.alloc(u32, n_nodes);
    @memset(out_cnt, 0);
    @memset(in_cnt, 0);
    for (edges) |e| {
        out_cnt[e.from] += 1;
        in_cnt[e.to] += 1;
    }

    const out_head = try alloc.alloc(u32, n_nodes + 1);
    const in_head = try alloc.alloc(u32, n_nodes + 1);
    out_head[0] = 0;
    in_head[0] = 0;
    for (0..n_nodes) |i| {
        out_head[i + 1] = out_head[i] + out_cnt[i];
        in_head[i + 1] = in_head[i] + in_cnt[i];
    }

    const out_edges = try alloc.alloc(u32, edges.len);
    const in_edges = try alloc.alloc(u32, edges.len);
    const out_cur = try alloc.alloc(u32, n_nodes);
    const in_cur = try alloc.alloc(u32, n_nodes);
    @memcpy(out_cur, out_head[0..n_nodes]);
    @memcpy(in_cur, in_head[0..n_nodes]);

    for (edges, 0..) |e, ei| {
        const e_idx: u32 = @intCast(ei);
        out_edges[out_cur[e.from]] = e_idx;
        out_cur[e.from] += 1;
        in_edges[in_cur[e.to]] = e_idx;
        in_cur[e.to] += 1;
    }

    return .{
        .n_nodes = n_nodes,
        .source = source,
        .sink = sink,
        .edges = edges,
        .out_head = out_head,
        .out_edges = out_edges,
        .in_head = in_head,
        .in_edges = in_edges,
    };
}
