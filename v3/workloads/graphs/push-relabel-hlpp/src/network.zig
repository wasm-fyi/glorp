const std = @import("std");

pub const RawEdge = struct {
    from: u32,
    to: u32,
    cap: i64,
};

pub const ResidualEdge = struct {
    to: u32,
    rev: u32,
    cap: i64,
    orig_cap: i64,
    flow: i64,
};

pub const FlowNetwork = struct {
    n: u32,
    source: u32,
    sink: u32,
    head: []u32,
    edges: []ResidualEdge,
    raw_edge_count: u32,

    pub fn build(
        alloc: std.mem.Allocator,
        n: u32,
        source: u32,
        sink: u32,
        raw_edges: []const RawEdge,
    ) !FlowNetwork {
        // Coalesce parallel edges between the same ordered pair (u, v) using std.mem.sort
        const sorted = try alloc.alloc(RawEdge, raw_edges.len);
        defer alloc.free(sorted);
        var valid_cnt: usize = 0;
        for (raw_edges) |e| {
            if (e.from == e.to or e.cap <= 0 or e.from >= n or e.to >= n) continue;
            sorted[valid_cnt] = e;
            valid_cnt += 1;
        }

        const active_slice = sorted[0..valid_cnt];
        std.mem.sort(RawEdge, active_slice, {}, struct {
            fn lessThan(_: void, a: RawEdge, b: RawEdge) bool {
                if (a.from != b.from) return a.from < b.from;
                return a.to < b.to;
            }
        }.lessThan);

        // Merge parallel edges in-place
        var merged_cnt: usize = 0;
        for (active_slice) |e| {
            if (merged_cnt > 0 and sorted[merged_cnt - 1].from == e.from and sorted[merged_cnt - 1].to == e.to) {
                sorted[merged_cnt - 1].cap += e.cap;
            } else {
                sorted[merged_cnt] = e;
                merged_cnt += 1;
            }
        }
        const merged = sorted[0..merged_cnt];

        const head = try alloc.alloc(u32, @as(usize, n) + 1);
        @memset(head, 0);

        for (merged) |e| {
            head[e.from + 1] += 1;
            head[e.to + 1] += 1;
        }
        for (1..head.len) |i| {
            head[i] += head[i - 1];
        }

        const total_arcs = head[n];
        const edges = try alloc.alloc(ResidualEdge, total_arcs);
        const write_pos = try alloc.alloc(u32, n);
        defer alloc.free(write_pos);
        @memcpy(write_pos, head[0..n]);

        for (merged) |e| {
            const fwd_idx = write_pos[e.from];
            write_pos[e.from] += 1;
            const rev_idx = write_pos[e.to];
            write_pos[e.to] += 1;

            edges[fwd_idx] = .{
                .to = e.to,
                .rev = rev_idx,
                .cap = e.cap,
                .orig_cap = e.cap,
                .flow = 0,
            };
            edges[rev_idx] = .{
                .to = e.from,
                .rev = fwd_idx,
                .cap = 0,
                .orig_cap = 0,
                .flow = 0,
            };
        }

        return .{
            .n = n,
            .source = source,
            .sink = sink,
            .head = head,
            .edges = edges,
            .raw_edge_count = @intCast(merged_cnt),
        };
    }

    pub fn degree(self: *const FlowNetwork, u: u32) u32 {
        return self.head[u + 1] - self.head[u];
    }

    pub fn totalCapacity(self: *const FlowNetwork) i64 {
        var total: i64 = 0;
        for (self.edges) |e| {
            total += e.orig_cap;
        }
        return total;
    }
};
