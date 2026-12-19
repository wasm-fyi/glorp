const std = @import("std");
const halton = @import("halton.zig");
const col = @import("collision.zig");

pub extern "prm_mem" fn prm_mem_upload_csr(
    nodes_ptr: [*]const col.Vec2,
    num_nodes: u64,
    row_ptr: [*]const u32,
    col_ptr: [*]const u32,
    len_ptr: [*]const f32,
    nnz: u64,
) void;

pub const Roadmap = struct {
    nodes: []col.Vec2,
    row_ptr: []u32,
    col_idx: []u32,
    edge_len: []f32,
    num_edges: usize,
};

const DistPair = struct {
    idx: u32,
    dist2: f32,
};

fn distPairLess(_: void, a: DistPair, b: DistPair) bool {
    return a.dist2 < b.dist2;
}

pub fn buildRoadmap(alloc: std.mem.Allocator, arena: col.Arena, target_nodes: usize, k_neighbors: usize) !Roadmap {
    var nodes = try alloc.alloc(col.Vec2, target_nodes);
    var count: usize = 0;

    // 1. Strategic doorway bridge waypoints to guarantee narrow passage connectivity
    const doorway_seeds = [_]col.Vec2{
        .{ .x = 32.0, .y = 20.2 }, .{ .x = 35.5, .y = 20.2 }, .{ .x = 39.0, .y = 20.2 },
        .{ .x = 32.0, .y = 67.2 }, .{ .x = 35.5, .y = 67.2 }, .{ .x = 39.0, .y = 67.2 },
        .{ .x = 78.0, .y = 42.5 }, .{ .x = 81.5, .y = 42.5 }, .{ .x = 85.0, .y = 42.5 },
        .{ .x = 78.0, .y = 77.8 }, .{ .x = 81.5, .y = 77.8 }, .{ .x = 85.0, .y = 77.8 },
    };
    for (doorway_seeds) |pt| {
        if (count < target_nodes and arena.pointClear(pt.x, pt.y)) {
            nodes[count] = pt;
            count += 1;
        }
    }

    // 2. Low-discrepancy Halton (base 2, base 3) sampling across arena
    var h_idx: u32 = 1;
    while (count < target_nodes and h_idx < 4096) : (h_idx += 1) {
        const x = 2.0 + halton.halton(h_idx, 2) * (col.ARENA_W - 4.0);
        const y = 2.0 + halton.halton(h_idx, 3) * (col.ARENA_H - 4.0);
        if (arena.pointClear(x, y)) {
            nodes[count] = .{ .x = x, .y = y };
            count += 1;
        }
    }
    const final_nodes = nodes[0..count];

    // 3. k-NN collision-checked edge construction (undirected symmetric adjacency)
    const max_deg = k_neighbors * 3;
    const adj_lists = try alloc.alloc(u32, count * max_deg);
    const adj_lens = try alloc.alloc(f32, count * max_deg);
    const adj_counts = try alloc.alloc(u32, count);
    @memset(adj_counts, 0);

    const cand = try alloc.alloc(DistPair, count);
    const max_r2: f32 = 28.0 * 28.0;

    for (0..count) |i| {
        var c_len: usize = 0;
        const pi = final_nodes[i];
        for (0..count) |j| {
            if (i == j) continue;
            const pj = final_nodes[j];
            const dx = pj.x - pi.x;
            const dy = pj.y - pi.y;
            const d2 = dx * dx + dy * dy;
            if (d2 <= max_r2) {
                cand[c_len] = .{ .idx = @intCast(j), .dist2 = d2 };
                c_len += 1;
            }
        }
        std.sort.pdq(DistPair, cand[0..c_len], {}, distPairLess);

        var added: usize = 0;
        for (cand[0..c_len]) |nb| {
            if (added >= k_neighbors) break;
            const j: usize = nb.idx;
            if (j < i) continue; // check each pair once, add symmetrically
            if (arena.segmentClear(pi, final_nodes[j])) {
                const dist = @sqrt(nb.dist2);
                const ci = adj_counts[i];
                const cj = adj_counts[j];
                if (ci < max_deg and cj < max_deg) {
                    adj_lists[i * max_deg + ci] = @intCast(j);
                    adj_lens[i * max_deg + ci] = dist;
                    adj_counts[i] = ci + 1;

                    adj_lists[j * max_deg + cj] = @intCast(i);
                    adj_lens[j * max_deg + cj] = dist;
                    adj_counts[j] = cj + 1;
                    added += 1;
                }
            }
        }
    }

    // 4. Pack into CSR and upload to secondary memory64
    var row_ptr = try alloc.alloc(u32, count + 1);
    var total_edges: usize = 0;
    for (0..count) |i| {
        row_ptr[i] = @intCast(total_edges);
        total_edges += adj_counts[i];
    }
    row_ptr[count] = @intCast(total_edges);

    var col_idx = try alloc.alloc(u32, total_edges);
    var edge_len = try alloc.alloc(f32, total_edges);
    var cursor: usize = 0;
    for (0..count) |i| {
        const deg = adj_counts[i];
        for (0..deg) |k| {
            col_idx[cursor] = adj_lists[i * max_deg + k];
            edge_len[cursor] = adj_lens[i * max_deg + k];
            cursor += 1;
        }
    }

    prm_mem_upload_csr(
        final_nodes.ptr,
        count,
        row_ptr.ptr,
        col_idx.ptr,
        edge_len.ptr,
        total_edges,
    );

    return .{
        .nodes = final_nodes,
        .row_ptr = row_ptr,
        .col_idx = col_idx,
        .edge_len = edge_len,
        .num_edges = total_edges,
    };
}
