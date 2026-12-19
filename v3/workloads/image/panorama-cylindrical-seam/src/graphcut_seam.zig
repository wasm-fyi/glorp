const std = @import("std");
const types = @import("types.zig");
const gain_comp = @import("gain_comp.zig");

const INF_CAP: i32 = 1_000_000_000;

const Edge = struct {
    to: u32,
    rev: u32,
    cap: i32,
};

// Dinic's exact s-t max-flow / min-cut solver using compact CSR adjacency in memory64
const DinicGraph = struct {
    n_nodes: usize,
    head: []i32,
    next: []i32,
    to: []u32,
    cap: []i32,
    edge_count: usize,
    level: []i32,
    cur: []i32,
    queue: []u32,
    pushes: u64,

    fn init(alloc: std.mem.Allocator, n_nodes: usize, max_edges: usize) !DinicGraph {
        const head = try alloc.alloc(i32, n_nodes);
        const next = try alloc.alloc(i32, max_edges);
        const to = try alloc.alloc(u32, max_edges);
        const cap = try alloc.alloc(i32, max_edges);
        const level = try alloc.alloc(i32, n_nodes);
        const cur = try alloc.alloc(i32, n_nodes);
        const queue = try alloc.alloc(u32, n_nodes);
        @memset(head, -1);
        return .{
            .n_nodes = n_nodes,
            .head = head,
            .next = next,
            .to = to,
            .cap = cap,
            .edge_count = 0,
            .level = level,
            .cur = cur,
            .queue = queue,
            .pushes = 0,
        };
    }

    inline fn addEdge(self: *DinicGraph, u: u32, v: u32, c_uv: i32, c_vu: i32) void {
        const e1 = self.edge_count;
        self.to[e1] = v;
        self.cap[e1] = c_uv;
        self.next[e1] = self.head[u];
        self.head[u] = @intCast(e1);

        const e2 = e1 + 1;
        self.to[e2] = u;
        self.cap[e2] = c_vu;
        self.next[e2] = self.head[v];
        self.head[v] = @intCast(e2);
        self.edge_count += 2;
    }

    fn bfs(self: *DinicGraph, s: u32, t: u32) bool {
        @memset(self.level, -1);
        self.level[s] = 0;
        var qh: usize = 0;
        var qt: usize = 0;
        self.queue[qt] = s;
        qt += 1;

        while (qh < qt) {
            const u = self.queue[qh];
            qh += 1;
            var ei = self.head[u];
            while (ei >= 0) {
                const eidx: usize = @intCast(ei);
                const v = self.to[eidx];
                if (self.cap[eidx] > 0 and self.level[v] < 0) {
                    self.level[v] = self.level[u] + 1;
                    if (v == t) return true;
                    self.queue[qt] = v;
                    qt += 1;
                }
                ei = self.next[eidx];
            }
        }
        return self.level[t] >= 0;
    }

    fn dfs(self: *DinicGraph, u: u32, t: u32, pushed: i32) i32 {
        if (u == t or pushed == 0) return pushed;
        var ei = self.cur[u];
        while (ei >= 0) {
            self.cur[u] = ei;
            const eidx: usize = @intCast(ei);
            const v = self.to[eidx];
            if (self.cap[eidx] > 0 and self.level[v] == self.level[u] + 1) {
                const tr = self.dfs(v, t, @min(pushed, self.cap[eidx]));
                if (tr > 0) {
                    self.cap[eidx] -= tr;
                    self.cap[eidx ^ 1] += tr;
                    self.pushes += 1;
                    return tr;
                }
            }
            ei = self.next[eidx];
        }
        self.cur[u] = -1;
        return 0;
    }

    fn maxFlow(self: *DinicGraph, s: u32, t: u32) i64 {
        var flow: i64 = 0;
        while (self.bfs(s, t)) {
            @memcpy(self.cur, self.head);
            while (true) {
                const pushed = self.dfs(s, t, INF_CAP);
                if (pushed == 0) break;
                flow += pushed;
            }
        }
        return flow;
    }

    fn markSourceReachable(self: *DinicGraph, s: u32, visited: []u8) void {
        @memset(visited, 0);
        var qh: usize = 0;
        var qt: usize = 0;
        visited[s] = 1;
        self.queue[qt] = s;
        qt += 1;
        while (qh < qt) {
            const u = self.queue[qh];
            qh += 1;
            var ei = self.head[u];
            while (ei >= 0) {
                const eidx: usize = @intCast(ei);
                const v = self.to[eidx];
                if (self.cap[eidx] > 0 and visited[v] == 0) {
                    visited[v] = 1;
                    self.queue[qt] = v;
                    qt += 1;
                }
                ei = self.next[eidx];
            }
        }
    }
};

pub const SeamResult = struct {
    total_cut_energy: u64,
    total_pushes: u64,
};

// Computes minimum-gradient GraphCut seams across all pairwise overlapping frames.
// For each pair (A, B), constructs a 4-connected s-t flow graph over the overlap region
// where edge weights penalize color discontinuity + gradient mismatch, runs Dinic s-t min-cut,
// and partitions overlap ownership cleanly between frame A and frame B.
pub fn findGraphCutSeams(
    alloc: std.mem.Allocator,
    frames: *[types.NUM_FRAMES]types.WarpedFrame,
    graph: *const gain_comp.OverlapGraph,
) !SeamResult {
    var total_cut: u64 = 0;
    var total_pushes: u64 = 0;

    // Sort overlap edges deterministically by overlap pixel count descending
    var order: [gain_comp.MAX_EDGES]usize = undefined;
    for (0..graph.count) |i| order[i] = i;
    const SortCtx = struct {
        g: *const gain_comp.OverlapGraph,
        pub fn lessThan(ctx: @This(), lhs: usize, rhs: usize) bool {
            const el = ctx.g.edges[lhs];
            const er = ctx.g.edges[rhs];
            if (el.overlap_pixels != er.overlap_pixels) return el.overlap_pixels > er.overlap_pixels;
            return el.a < er.a or (el.a == er.a and el.b < er.b);
        }
    };
    std.sort.insertion(usize, order[0..graph.count], SortCtx{ .g = graph }, SortCtx.lessThan);

    for (0..graph.count) |oi| {
        const edge = graph.edges[order[oi]];
        const fa = &frames[edge.a];
        const fb = &frames[edge.b];

        // Pad overlap ROI by 1 pixel on each side to anchor boundary pixels to SOURCE (A-only) / SINK (B-only)
        const rx0 = edge.x0 - 1;
        const ry0 = edge.y0 - 1;
        const rw = edge.w + 2;
        const rh = edge.h + 2;

        // Work at 2x2 superpixel grid if ROI is large, or full resolution for crisp seams.
        // At 128x96 frames, overlap is ~80x96 -> 40x48 = 1,920 nodes at 2x2 or 7,680 full.
        // Full resolution ~7,680 nodes is fast (~2ms) and gives pixel-exact seams!
        const n_pix = rw * rh;
        const src_node: u32 = @intCast(n_pix);
        const snk_node: u32 = @intCast(n_pix + 1);
        const max_edges = n_pix * 6 + 16;

        var dinic = try DinicGraph.init(alloc, n_pix + 2, max_edges);

        // Precompute per-ROI pixel mismatch energy & terminal masks
        const diff_cost = try alloc.alloc(f32, n_pix);
        const in_a = try alloc.alloc(u8, n_pix);
        const in_b = try alloc.alloc(u8, n_pix);
        @memset(diff_cost, 0.0);
        @memset(in_a, 0);
        @memset(in_b, 0);

        for (0..rh) |ly| {
            const gy = ry0 + @as(i32, @intCast(ly));
            for (0..rw) |lx| {
                const gx = rx0 + @as(i32, @intCast(lx));
                const idx = ly * rw + lx;

                const valid_a = (gx >= fa.roi.x0 and gx < fa.roi.x0 + @as(i32, @intCast(fa.roi.w)) and
                    gy >= fa.roi.y0 and gy < fa.roi.y0 + @as(i32, @intCast(fa.roi.h)));
                const valid_b = (gx >= fb.roi.x0 and gx < fb.roi.x0 + @as(i32, @intCast(fb.roi.w)) and
                    gy >= fb.roi.y0 and gy < fb.roi.y0 + @as(i32, @intCast(fb.roi.h)));

                var ia: usize = 0;
                var ib: usize = 0;
                var has_a = false;
                var has_b = false;

                if (valid_a) {
                    ia = @as(usize, @intCast(gy - fa.roi.y0)) * fa.roi.w + @as(usize, @intCast(gx - fa.roi.x0));
                    has_a = fa.valid[ia] != 0 and fa.seam[ia] != 0;
                }
                if (valid_b) {
                    ib = @as(usize, @intCast(gy - fb.roi.y0)) * fb.roi.w + @as(usize, @intCast(gx - fb.roi.x0));
                    has_b = fb.valid[ib] != 0 and fb.seam[ib] != 0;
                }

                in_a[idx] = if (has_a) 1 else 0;
                in_b[idx] = if (has_b) 1 else 0;

                if (has_a and !has_b) {
                    // Must belong to frame A -> infinite edge from SOURCE
                    dinic.addEdge(src_node, @intCast(idx), INF_CAP, 0);
                } else if (has_b and !has_a) {
                    // Must belong to frame B -> infinite edge to SINK
                    dinic.addEdge(@intCast(idx), snk_node, INF_CAP, 0);
                } else if (has_a and has_b) {
                    // Overlap pixel: color difference + gradient difference
                    const dr = @abs(fa.img.r[ia] - fb.img.r[ib]);
                    const dg = @abs(fa.img.g[ia] - fb.img.g[ib]);
                    const db = @abs(fa.img.b[ia] - fb.img.b[ib]);
                    const color_err = dr + dg + db;
                    const grad_err = @abs(fa.grad[ia] - fb.grad[ib]) + 0.15 * (fa.grad[ia] + fb.grad[ib]);
                    // Anchor left/right borders if both frames happened to terminate identically
                    if (lx == 0) {
                        dinic.addEdge(src_node, @intCast(idx), INF_CAP, 0);
                    } else if (lx + 1 == rw) {
                        dinic.addEdge(@intCast(idx), snk_node, INF_CAP, 0);
                    }
                    diff_cost[idx] = color_err * 1.4 + grad_err * 0.85 + 0.015;
                }
            }
        }

        // Connect 4-neighbors with symmetric Kwatra minimum-gradient seam capacities
        for (0..rh) |ly| {
            for (0..rw) |lx| {
                const u = ly * rw + lx;
                if (in_a[u] == 0 and in_b[u] == 0) continue;

                // Horizontal neighbor (u, u+1)
                if (lx + 1 < rw) {
                    const v = u + 1;
                    if (in_a[v] != 0 or in_b[v] != 0) {
                        const c_f = (diff_cost[u] + diff_cost[v]) * 512.0 + 1.0;
                        const cap: i32 = @max(1, @as(i32, @intFromFloat(c_f)));
                        dinic.addEdge(@intCast(u), @intCast(v), cap, cap);
                    }
                }
                // Vertical neighbor (u, u+rw)
                if (ly + 1 < rh) {
                    const v = u + rw;
                    if (in_a[v] != 0 or in_b[v] != 0) {
                        const c_f = (diff_cost[u] + diff_cost[v]) * 512.0 + 1.0;
                        const cap: i32 = @max(1, @as(i32, @intFromFloat(c_f)));
                        dinic.addEdge(@intCast(u), @intCast(v), cap, cap);
                    }
                }
            }
        }

        const cut_val = dinic.maxFlow(src_node, snk_node);
        total_cut +%= @intCast(@max(0, cut_val));
        total_pushes +%= dinic.pushes;

        const visited = try alloc.alloc(u8, n_pix + 2);
        dinic.markSourceReachable(src_node, visited);

        // Apply crisp s-t min-cut partition to overlap pixels
        for (0..rh) |ly| {
            const gy = ry0 + @as(i32, @intCast(ly));
            for (0..rw) |lx| {
                const gx = rx0 + @as(i32, @intCast(lx));
                const idx = ly * rw + lx;
                if (in_a[idx] != 0 and in_b[idx] != 0) {
                    const ia = @as(usize, @intCast(gy - fa.roi.y0)) * fa.roi.w + @as(usize, @intCast(gx - fa.roi.x0));
                    const ib = @as(usize, @intCast(gy - fb.roi.y0)) * fb.roi.w + @as(usize, @intCast(gx - fb.roi.x0));
                    if (visited[idx] != 0) {
                        // Source side -> frame A owns this pixel
                        fa.seam[ia] = 1;
                        fb.seam[ib] = 0;
                    } else {
                        // Sink side -> frame B owns this pixel
                        fa.seam[ia] = 0;
                        fb.seam[ib] = 1;
                    }
                }
            }
        }
    }

    return .{
        .total_cut_energy = total_cut,
        .total_pushes = total_pushes,
    };
}
