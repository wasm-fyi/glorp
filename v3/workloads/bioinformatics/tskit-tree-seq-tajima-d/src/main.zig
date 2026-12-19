const std = @import("std");
const ts_mod = @import("tree_seq.zig");

var arena_buf: [512 * 1024]u8 align(16) = undefined;

fn splitMix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn buildSyntheticArg(alloc: std.mem.Allocator) !ts_mod.TreeSequence {
    const n_samples: usize = 64; // 32 in pop 0, 32 in pop 1
    const seq_len: f64 = 100_000.0;
    const n_windows: usize = 32;
    const win_len: f64 = seq_len / @as(f64, @floatFromInt(n_windows));

    var nodes: std.ArrayListUnmanaged(ts_mod.Node) = .empty;
    var edges: std.ArrayListUnmanaged(ts_mod.Edge) = .empty;
    var sites: std.ArrayListUnmanaged(ts_mod.Site) = .empty;
    var mutations: std.ArrayListUnmanaged(ts_mod.Mutation) = .empty;

    // Sample nodes 0..63
    for (0..n_samples) |i| {
        try nodes.append(alloc, .{
            .time = 0.0,
            .pop = if (i < 32) 0 else 1,
            .is_sample = true,
        });
    }

    var rng: u64 = 0x54534b4954323032;

    // Initial coalescent tree over [0, L)
    // Pop 0 coalesces to root_0, Pop 1 coalesces to root_1, then root_0 + root_1 -> grand_root
    var active0: [32]u32 = undefined;
    var active1: [32]u32 = undefined;
    for (0..32) |i| {
        active0[i] = @intCast(i);
        active1[i] = @intCast(i + 32);
    }

    var cur_time: f64 = 12.0;
    var len0: usize = 32;
    while (len0 > 1) {
        const i = @as(usize, @intCast(splitMix64(&rng) % len0));
        const a = active0[i];
        active0[i] = active0[len0 - 1];
        len0 -= 1;

        const j = @as(usize, @intCast(splitMix64(&rng) % len0));
        const b = active0[j];
        active0[j] = active0[len0 - 1];
        len0 -= 1;

        cur_time += 4.0 + @as(f64, @floatFromInt(splitMix64(&rng) & 15));
        const p: u32 = @intCast(nodes.items.len);
        try nodes.append(alloc, .{ .time = cur_time, .pop = 0, .is_sample = false });
        try edges.append(alloc, .{ .left = 0.0, .right = seq_len, .parent = p, .child = a });
        try edges.append(alloc, .{ .left = 0.0, .right = seq_len, .parent = p, .child = b });
        active0[len0] = p;
        len0 += 1;
    }

    var cur_time1: f64 = 15.0;
    var len1: usize = 32;
    while (len1 > 1) {
        const i = @as(usize, @intCast(splitMix64(&rng) % len1));
        const a = active1[i];
        active1[i] = active1[len1 - 1];
        len1 -= 1;

        const j = @as(usize, @intCast(splitMix64(&rng) % len1));
        const b = active1[j];
        active1[j] = active1[len1 - 1];
        len1 -= 1;

        cur_time1 += 5.0 + @as(f64, @floatFromInt(splitMix64(&rng) & 15));
        const p: u32 = @intCast(nodes.items.len);
        try nodes.append(alloc, .{ .time = cur_time1, .pop = 1, .is_sample = false });
        try edges.append(alloc, .{ .left = 0.0, .right = seq_len, .parent = p, .child = a });
        try edges.append(alloc, .{ .left = 0.0, .right = seq_len, .parent = p, .child = b });
        active1[len1] = p;
        len1 += 1;
    }

    const deep_time = @max(cur_time, cur_time1) + 120.0;
    const grand_root: u32 = @intCast(nodes.items.len);
    try nodes.append(alloc, .{ .time = deep_time, .pop = 0, .is_sample = false });
    try edges.append(alloc, .{ .left = 0.0, .right = seq_len, .parent = grand_root, .child = active0[0] });
    try edges.append(alloc, .{ .left = 0.0, .right = seq_len, .parent = grand_root, .child = active1[0] });

    // Perform 31 SPR recombination events at breakpoints w * win_len
    // Each SPR detaches a subtree edge and re-grafts via new parent node across [bp, L)
    for (1..n_windows) |w| {
        const bp = @as(f64, @floatFromInt(w)) * win_len;
        // Pick an edge covering bp whose child is not grand_root and whose parent is not grand_root
        var cand_idx: usize = 0;
        for (0..16) |_| {
            const k = @as(usize, @intCast(splitMix64(&rng) % edges.items.len));
            const e = edges.items[k];
            if (e.left < bp and e.right > bp and e.parent != grand_root) {
                cand_idx = k;
                break;
            }
        }
        const target_edge = edges.items[cand_idx];
        const child = target_edge.child;
        const old_right = target_edge.right;
        edges.items[cand_idx].right = bp;

        // Pick another edge in the opposite or same pop covering bp to regraft onto
        var graft_idx: usize = 0;
        for (0..32) |_| {
            const k = @as(usize, @intCast(splitMix64(&rng) % edges.items.len));
            const e = edges.items[k];
            if (k != cand_idx and e.left <= bp and e.right > bp and e.child != child and e.parent != child and
                nodes.items[e.parent].time > nodes.items[child].time + 2.0)
            {
                graft_idx = k;
                break;
            }
        }

        const g = edges.items[graft_idx];
        if (g.left <= bp and g.right > bp and g.child != child and nodes.items[g.parent].time > nodes.items[child].time + 2.0) {
            const g_old_right = g.right;
            edges.items[graft_idx].right = bp;

            const new_t = 0.5 * (nodes.items[g.parent].time + @max(nodes.items[g.child].time, nodes.items[child].time));
            const new_node: u32 = @intCast(nodes.items.len);
            try nodes.append(alloc, .{ .time = new_t, .pop = nodes.items[g.parent].pop, .is_sample = false });

            try edges.append(alloc, .{ .left = bp, .right = g_old_right, .parent = g.parent, .child = new_node });
            try edges.append(alloc, .{ .left = bp, .right = g_old_right, .parent = new_node, .child = g.child });
            try edges.append(alloc, .{ .left = bp, .right = old_right, .parent = new_node, .child = child });
        } else {
            // Fallback: graft onto grand_root
            try edges.append(alloc, .{ .left = bp, .right = old_right, .parent = grand_root, .child = child });
        }
    }

    // Generate 640 segregating sites sorted strictly by position
    const n_sites: usize = 640;
    for (0..n_sites) |s| {
        const pos = (@as(f64, @floatFromInt(s)) + 0.37) * (seq_len / @as(f64, @floatFromInt(n_sites)));
        const anc: u8 = @intCast(splitMix64(&rng) & 3);
        const der: u8 = (anc + 1) & 3;
        try sites.append(alloc, .{ .position = pos, .ancestral_state = anc });

        // Pick a valid node that has an active edge covering pos
        var mut_node: u32 = @intCast(splitMix64(&rng) % n_samples);
        for (0..12) |_| {
            const k = @as(usize, @intCast(splitMix64(&rng) % edges.items.len));
            const e = edges.items[k];
            if (e.left <= pos and e.right > pos) {
                mut_node = e.child;
                break;
            }
        }
        try mutations.append(alloc, .{
            .site = @intCast(s),
            .node = mut_node,
            .derived_state = der,
        });
    }

    return ts_mod.TreeSequence{
        .sequence_length = seq_len,
        .nodes = nodes.items,
        .edges = edges.items,
        .sites = sites.items,
        .mutations = mutations.items,
    };
}

export fn benchmark() u64 {
    var fba = std.heap.FixedBufferAllocator.init(&arena_buf);
    const alloc = fba.allocator();

    const ts = buildSyntheticArg(alloc) catch return 0;
    const stats = ts.analyze(alloc) catch return 0;

    var h = std.hash.Wyhash.init(0x74736b69745f64);
    const quant_pi: u64 = @intFromFloat(@round(stats.pi * 1e6));
    const quant_tw: u64 = @intFromFloat(@round(stats.theta_w * 1e6));
    const quant_td: i64 = @intFromFloat(@round(stats.tajima_d * 1e6));
    const quant_fst: i64 = @intFromFloat(@round(stats.hudson_fst * 1e6));
    const quant_tbl: u64 = @intFromFloat(@round(stats.total_branch_length_sum * 1e3));

    h.update(std.mem.asBytes(&quant_pi));
    h.update(std.mem.asBytes(&quant_tw));
    h.update(std.mem.asBytes(&quant_td));
    h.update(std.mem.asBytes(&quant_fst));
    h.update(std.mem.asBytes(&stats.seg_sites));
    h.update(std.mem.asBytes(&stats.num_trees));
    h.update(std.mem.asBytes(&quant_tbl));
    return h.final();
}
