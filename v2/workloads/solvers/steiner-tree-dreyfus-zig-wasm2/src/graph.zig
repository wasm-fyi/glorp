const std = @import("std");

pub const INF_W: u32 = 0x3FFF_FFFF;

pub const Edge = struct {
    u: u16,
    v: u16,
    w: u32,
};

pub const Graph = struct {
    n: usize,
    adj_mat: []u32,
    edges: []Edge,

    pub fn init(alloc: std.mem.Allocator, n: usize, edges_in: []const Edge) !Graph {
        const adj = try alloc.alloc(u32, n * n);
        @memset(adj, INF_W);
        for (0..n) |i| {
            adj[i * n + i] = 0;
        }
        const edges = try alloc.alloc(Edge, edges_in.len);
        for (edges_in, 0..) |e, idx| {
            edges[idx] = e;
            const uv = adj[@as(usize, e.u) * n + @as(usize, e.v)];
            if (e.w < uv) {
                adj[@as(usize, e.u) * n + @as(usize, e.v)] = e.w;
                adj[@as(usize, e.v) * n + @as(usize, e.u)] = e.w;
            }
        }
        return Graph{
            .n = n,
            .adj_mat = adj,
            .edges = edges,
        };
    }

    pub fn weight(self: Graph, u: usize, v: usize) u32 {
        return self.adj_mat[u * self.n + v];
    }
};

pub const ShortestPaths = struct {
    n: usize,
    dist: []u32,
    next_hop: []u16,

    pub fn compute(alloc: std.mem.Allocator, g: Graph) !ShortestPaths {
        const n = g.n;
        const dist = try alloc.alloc(u32, n * n);
        const next_hop = try alloc.alloc(u16, n * n);

        for (0..n) |u| {
            for (0..n) |v| {
                const w = g.adj_mat[u * n + v];
                dist[u * n + v] = w;
                next_hop[u * n + v] = if (u == v or w >= INF_W) std.math.maxInt(u16) else @intCast(v);
            }
        }

        // Floyd-Warshall all-pairs shortest path closure with deterministic tie-breaking
        for (0..n) |mid| {
            for (0..n) |u| {
                const d_um = dist[u * n + mid];
                if (d_um >= INF_W) continue;
                for (0..n) |v| {
                    const d_mv = dist[mid * n + v];
                    if (d_mv >= INF_W) continue;
                    const cand = d_um + d_mv;
                    if (cand < dist[u * n + v]) {
                        dist[u * n + v] = cand;
                        next_hop[u * n + v] = next_hop[u * n + mid];
                    }
                }
            }
        }

        return ShortestPaths{
            .n = n,
            .dist = dist,
            .next_hop = next_hop,
        };
    }

    pub inline fn getDist(self: ShortestPaths, u: usize, v: usize) u32 {
        return self.dist[u * self.n + v];
    }

    pub fn tracePathEdges(
        self: ShortestPaths,
        g: Graph,
        u_start: usize,
        v_end: usize,
        out_edges: *std.ArrayList(Edge),
        alloc: std.mem.Allocator,
    ) !void {
        var cur = u_start;
        while (cur != v_end) {
            const nxt_raw = self.next_hop[cur * self.n + v_end];
            if (nxt_raw == std.math.maxInt(u16)) return error.Unreachable;
            const nxt: usize = nxt_raw;
            const a: u16 = @intCast(@min(cur, nxt));
            const b: u16 = @intCast(@max(cur, nxt));
            try out_edges.append(alloc, Edge{
                .u = a,
                .v = b,
                .w = g.weight(cur, nxt),
            });
            cur = nxt;
        }
    }
};
