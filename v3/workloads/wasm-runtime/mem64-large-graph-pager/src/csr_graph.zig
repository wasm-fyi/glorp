const std = @import("std");
const policies = @import("table64_policies.zig");

pub const RawEdge = struct {
    src: u32,
    dst: u32,
    raw_w: u32,
};

pub const CsrGraph = struct {
    num_vertices: u64,
    num_edges: u64,
    row_ptr: []u64, // length = num_vertices + 1 (64-bit CSR offsets)
    col_idx: []u32, // length = num_edges
    weights: []u32, // length = num_edges
    out_weight_sum: []u64, // length = num_vertices

    pub fn outDegree(self: *const CsrGraph, v: u32) u32 {
        const idx: u64 = v;
        return @intCast(self.row_ptr[idx + 1] - self.row_ptr[idx]);
    }

    pub fn ptrOffsetBytes(self: *const CsrGraph, v: u32) u64 {
        // Explicit 64-bit pointer arithmetic check across wasm64 address space
        const base_addr: u64 = @intFromPtr(self.col_idx.ptr);
        const elem_ptr: [*]const u32 = self.col_idx.ptr + self.row_ptr[v];
        const elem_addr: u64 = @intFromPtr(elem_ptr);
        return elem_addr - base_addr;
    }
};

fn rawEdgeLess(_: void, a: RawEdge, b: RawEdge) bool {
    if (a.src != b.src) return a.src < b.src;
    if (a.dst != b.dst) return a.dst < b.dst;
    return a.raw_w < b.raw_w;
}

/// Generates a deterministic multi-community scale-free + small-world directed graph
/// and packs it into a deduplicated 64-bit-offset CSR representation.
pub fn buildSyntheticCsr(
    alloc: std.mem.Allocator,
    num_vertices: u32,
    policy_idx: usize,
    seed: u64,
) !CsrGraph {
    var rng = seed;
    const n_u64: u64 = num_vertices;

    // 1. Generate raw directed edges:
    //    - 64 communities of (num_vertices / 64) vertices with dense local links
    //    - Preferential attachment targets (power-law hubs)
    //    - Ring + skip-chord links for guaranteed global diameter reachability
    const max_raw_edges: usize = @as(usize, num_vertices) * 7;
    const raw = try alloc.alloc(RawEdge, max_raw_edges);
    const est_deg = try alloc.alloc(u32, num_vertices);
    @memset(est_deg, 1);

    var edge_count: usize = 0;
    const comm_size: u32 = @max(num_vertices / 64, 1);

    var u: u32 = 0;
    while (u < num_vertices) : (u += 1) {
        // Local backbone ring + skip-chord
        const next1 = (u + 1) % num_vertices;
        const next7 = (u + 7) % num_vertices;
        raw[edge_count] = .{ .src = u, .dst = next1, .raw_w = @truncate(policies.splitmix64(&rng)) };
        edge_count += 1;
        raw[edge_count] = .{ .src = u, .dst = next7, .raw_w = @truncate(policies.splitmix64(&rng)) };
        edge_count += 1;

        // Intra-community edges (3 per vertex)
        const comm_base = (u / comm_size) * comm_size;
        var k: u32 = 0;
        while (k < 3) : (k += 1) {
            const r = policies.splitmix64(&rng);
            var dst = comm_base + @as(u32, @intCast(r % comm_size));
            if (dst == u) dst = comm_base + ((u + 1) % comm_size);
            raw[edge_count] = .{ .src = u, .dst = dst, .raw_w = @truncate(r >> 16) };
            edge_count += 1;
            est_deg[dst] +|= 1;
        }

        // Power-law preferential hub shortcuts + cross-community bridges (2 per vertex)
        var b: u32 = 0;
        while (b < 2) : (b += 1) {
            const r1 = policies.splitmix64(&rng);
            const r2 = policies.splitmix64(&rng);
            // Skewed sampling toward lower-ID hubs + quadratic bias
            const bucket = @as(u32, @intCast((r1 & 0xFFFF) * (r1 & 0xFFFF) >> 32));
            const hub_cand = @as(u32, @intCast(((@as(u64, bucket) * n_u64) >> 16) % n_u64));
            const dst = if ((r2 & 3) == 0)
                @as(u32, @intCast((r2 >> 8) % n_u64))
            else
                hub_cand;
            if (dst != u) {
                raw[edge_count] = .{ .src = u, .dst = dst, .raw_w = @truncate(r2 >> 24) };
                edge_count += 1;
                est_deg[dst] +|= 1;
            }
        }
    }

    // 2. Sort and deduplicate (src, dst) pairs
    std.sort.pdq(RawEdge, raw[0..edge_count], {}, rawEdgeLess);

    var unique_count: usize = 0;
    var i: usize = 0;
    while (i < edge_count) : (i += 1) {
        if (unique_count > 0 and
            raw[unique_count - 1].src == raw[i].src and
            raw[unique_count - 1].dst == raw[i].dst)
        {
            continue;
        }
        raw[unique_count] = raw[i];
        unique_count += 1;
    }

    // 3. Allocate 64-bit CSR arrays
    const row_ptr = try alloc.alloc(u64, @as(usize, num_vertices) + 1);
    @memset(row_ptr, 0);
    for (raw[0..unique_count]) |e| {
        row_ptr[@as(usize, e.src) + 1] += 1;
    }
    var v: usize = 0;
    while (v < num_vertices) : (v += 1) {
        row_ptr[v + 1] += row_ptr[v];
    }

    const col_idx = try alloc.alloc(u32, unique_count);
    const weights = try alloc.alloc(u32, unique_count);
    const out_weight_sum = try alloc.alloc(u64, num_vertices);
    @memset(out_weight_sum, 0);

    const policy_fn = policies.EDGE_POLICIES[policy_idx % policies.EDGE_POLICIES.len];

    for (raw[0..unique_count], 0..) |e, idx| {
        col_idx[idx] = e.dst;
        const src_deg: u32 = @intCast(row_ptr[@as(usize, e.src) + 1] - row_ptr[e.src]);
        const ctx = policies.EdgePolicyContext{
            .num_vertices = n_u64,
            .src_deg = src_deg,
            .dst_deg = est_deg[e.dst],
            .edge_ordinal = @intCast(idx),
        };
        // Indirect dispatch via table64
        const w = policy_fn(&ctx, e.raw_w);
        weights[idx] = w;
        out_weight_sum[e.src] += w;
    }

    return CsrGraph{
        .num_vertices = n_u64,
        .num_edges = @intCast(unique_count),
        .row_ptr = row_ptr,
        .col_idx = col_idx,
        .weights = weights,
        .out_weight_sum = out_weight_sum,
    };
}

/// Builds the transpose CSR graph (incoming edges for pull-based PageRank & Kosaraju/BFS).
pub fn buildTranspose(alloc: std.mem.Allocator, g: *const CsrGraph) !CsrGraph {
    const n: usize = @intCast(g.num_vertices);
    const m: usize = @intCast(g.num_edges);

    const t_row_ptr = try alloc.alloc(u64, n + 1);
    @memset(t_row_ptr, 0);

    for (g.col_idx) |dst| {
        t_row_ptr[@as(usize, dst) + 1] += 1;
    }
    var i: usize = 0;
    while (i < n) : (i += 1) {
        t_row_ptr[i + 1] += t_row_ptr[i];
    }

    const t_col_idx = try alloc.alloc(u32, m);
    const t_weights = try alloc.alloc(u32, m);
    const t_out_sum = try alloc.alloc(u64, n);
    @memset(t_out_sum, 0);

    const cursor = try alloc.alloc(u64, n);
    @memcpy(cursor, t_row_ptr[0..n]);

    var u: usize = 0;
    while (u < n) : (u += 1) {
        const start: usize = @intCast(g.row_ptr[u]);
        const end: usize = @intCast(g.row_ptr[u + 1]);
        var e: usize = start;
        while (e < end) : (e += 1) {
            const dst: usize = g.col_idx[e];
            const pos: usize = @intCast(cursor[dst]);
            cursor[dst] += 1;
            t_col_idx[pos] = @intCast(u);
            t_weights[pos] = g.weights[e];
            t_out_sum[dst] += g.weights[e];
        }
    }

    return CsrGraph{
        .num_vertices = g.num_vertices,
        .num_edges = g.num_edges,
        .row_ptr = t_row_ptr,
        .col_idx = t_col_idx,
        .weights = t_weights,
        .out_weight_sum = t_out_sum,
    };
}
