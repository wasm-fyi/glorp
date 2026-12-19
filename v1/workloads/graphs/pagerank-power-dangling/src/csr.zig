const std = @import("std");

pub const Edge = struct {
    u: u32,
    v: u32,
};

pub const CsrGraph = struct {
    n: u32,
    m: u32,
    row_ptr: []u32,
    col_idx: []u32,
    out_deg: []u32,
    dangling_nodes: []u32,

    pub fn build(alloc: std.mem.Allocator, n: u32, edges_in: []const Edge) !CsrGraph {
        const edges = try alloc.alloc(Edge, edges_in.len);
        @memcpy(edges, edges_in);

        const edgeLess = struct {
            fn f(_: void, a: Edge, b: Edge) bool {
                if (a.u != b.u) return a.u < b.u;
                return a.v < b.v;
            }
        }.f;
        std.sort.pdq(Edge, edges, {}, edgeLess);

        // Deduplicate directed edges (ignore self-loops)
        var unique_m: usize = 0;
        var prev_u: u32 = std.math.maxInt(u32);
        var prev_v: u32 = std.math.maxInt(u32);
        for (edges) |e| {
            if (e.u >= n or e.v >= n or e.u == e.v) continue;
            if (e.u == prev_u and e.v == prev_v) continue;
            edges[unique_m] = e;
            unique_m += 1;
            prev_u = e.u;
            prev_v = e.v;
        }

        const row_ptr = try alloc.alloc(u32, n + 1);
        const out_deg = try alloc.alloc(u32, n);
        @memset(row_ptr, 0);
        @memset(out_deg, 0);

        for (edges[0..unique_m]) |e| {
            out_deg[e.u] += 1;
        }

        var sum: u32 = 0;
        var dangling_count: usize = 0;
        for (0..n) |i| {
            row_ptr[i] = sum;
            sum += out_deg[i];
            if (out_deg[i] == 0) dangling_count += 1;
        }
        row_ptr[n] = sum;

        const col_idx = try alloc.alloc(u32, unique_m);
        const cursor = try alloc.alloc(u32, n);
        @memcpy(cursor, row_ptr[0..n]);
        for (edges[0..unique_m]) |e| {
            const pos = cursor[e.u];
            col_idx[pos] = e.v;
            cursor[e.u] = pos + 1;
        }

        const dangling_nodes = try alloc.alloc(u32, dangling_count);
        var di: usize = 0;
        for (0..n) |i| {
            if (out_deg[i] == 0) {
                dangling_nodes[di] = @intCast(i);
                di += 1;
            }
        }

        return CsrGraph{
            .n = n,
            .m = @intCast(unique_m),
            .row_ptr = row_ptr,
            .col_idx = col_idx,
            .out_deg = out_deg,
            .dangling_nodes = dangling_nodes,
        };
    }
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

/// Generates a scale-free web-like directed graph with hubs, backlinks, and dangling sinks.
pub fn generateWebGraph(alloc: std.mem.Allocator, n: u32, avg_deg: u32, dangling_pct: u32, seed: u64) !CsrGraph {
    var rng = seed;
    const max_edges: usize = @as(usize, n) * @as(usize, avg_deg) + 64;
    var list = try alloc.alloc(Edge, max_edges);
    var count: usize = 0;

    // Seed core cycle on first 16 nodes
    const core: u32 = @min(n, 16);
    for (0..core) |i| {
        const u: u32 = @intCast(i);
        const v: u32 = (u + 1) % core;
        list[count] = .{ .u = u, .v = v };
        count += 1;
    }

    // Preferential attachment via in-target pool + dangling sinks
    var i: u32 = 0;
    while (i < n) : (i += 1) {
        const is_dangling = (i * 100 / n) >= (100 - dangling_pct);
        if (is_dangling) continue;

        const deg = 1 + @as(u32, @intCast(splitmix64(&rng) % (avg_deg * 2 - 1)));
        var d: u32 = 0;
        while (d < deg and count < max_edges) : (d += 1) {
            // Bias 65% of links toward low-index authority hubs
            const r = splitmix64(&rng);
            const target: u32 = if ((r & 31) < 21) blk: {
                const hub_span = @max(@as(u32, 8), n / 8);
                const x = @as(u32, @intCast((r >> 8) % hub_span));
                const y = @as(u32, @intCast((r >> 24) % hub_span));
                break :blk @min(x, y);
            } else @intCast((r >> 8) % n);

            if (target != i) {
                list[count] = .{ .u = i, .v = target };
                count += 1;
            }
        }
    }

    return CsrGraph.build(alloc, n, list[0..count]);
}
