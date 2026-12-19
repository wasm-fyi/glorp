const std = @import("std");
const col = @import("collision.zig");
const rm = @import("roadmap.zig");

pub extern "prm_mem" fn prm_csr_span(u: u64, out_end: *i32) i32;
pub extern "prm_mem" fn prm_csr_edge(e: u64, out_len: *f32) i32;

const HeapNode = struct {
    node: u32,
    f_score: f32,
};

const MinHeap = struct {
    items: []HeapNode,
    len: usize,

    fn push(self: *MinHeap, item: HeapNode) void {
        var idx = self.len;
        self.items[idx] = item;
        self.len += 1;
        while (idx > 0) {
            const p = (idx - 1) >> 1;
            if (self.items[p].f_score <= self.items[idx].f_score) break;
            const tmp = self.items[p];
            self.items[p] = self.items[idx];
            self.items[idx] = tmp;
            idx = p;
        }
    }

    fn pop(self: *MinHeap) ?HeapNode {
        if (self.len == 0) return null;
        const top = self.items[0];
        self.len -= 1;
        if (self.len > 0) {
            self.items[0] = self.items[self.len];
            var idx: usize = 0;
            while (true) {
                const l = idx * 2 + 1;
                const r = l + 1;
                var best = idx;
                if (l < self.len and self.items[l].f_score < self.items[best].f_score) best = l;
                if (r < self.len and self.items[r].f_score < self.items[best].f_score) best = r;
                if (best == idx) break;
                const tmp = self.items[idx];
                self.items[idx] = self.items[best];
                self.items[best] = tmp;
                idx = best;
            }
        }
        return top;
    }
};

pub const QueryResult = struct {
    found: bool,
    raw_cost: f32,
    smoothed_cost: f32,
    expansions: u32,
    waypoints: u32,
};

inline fn dist2d(a: col.Vec2, b: col.Vec2) f32 {
    const dx = a.x - b.x;
    const dy = a.y - b.y;
    return @sqrt(dx * dx + dy * dy);
}

fn attachEndpoint(arena: col.Arena, roadmap: rm.Roadmap, pt: col.Vec2) ?struct { node: u32, dist: f32 } {
    var best_node: ?u32 = null;
    var best_dist: f32 = std.math.inf(f32);
    for (roadmap.nodes, 0..) |n, idx| {
        const d = dist2d(pt, n);
        if (d < best_dist and arena.segmentClear(pt, n)) {
            best_dist = d;
            best_node = @intCast(idx);
        }
    }
    if (best_node) |u| return .{ .node = u, .dist = best_dist };
    return null;
}

pub fn queryPath(
    alloc: std.mem.Allocator,
    arena: col.Arena,
    roadmap: rm.Roadmap,
    start: col.Vec2,
    goal: col.Vec2,
) !QueryResult {
    if (arena.segmentClear(start, goal)) {
        const d = dist2d(start, goal);
        return .{ .found = true, .raw_cost = d, .smoothed_cost = d, .expansions = 1, .waypoints = 2 };
    }

    const s_att = attachEndpoint(arena, roadmap, start) orelse {
        return .{ .found = false, .raw_cost = 0.0, .smoothed_cost = 0.0, .expansions = 0, .waypoints = 0 };
    };
    const g_att = attachEndpoint(arena, roadmap, goal) orelse {
        return .{ .found = false, .raw_cost = 0.0, .smoothed_cost = 0.0, .expansions = 0, .waypoints = 0 };
    };

    const n = roadmap.nodes.len;
    const g_score = try alloc.alloc(f32, n);
    const parent = try alloc.alloc(i32, n);
    const closed = try alloc.alloc(u8, n);
    @memset(g_score, std.math.inf(f32));
    @memset(parent, -1);
    @memset(closed, 0);

    const heap_buf = try alloc.alloc(HeapNode, n * 4);
    var open = MinHeap{ .items = heap_buf, .len = 0 };

    const goal_pt = roadmap.nodes[g_att.node];
    g_score[s_att.node] = 0.0;
    open.push(.{ .node = s_att.node, .f_score = dist2d(roadmap.nodes[s_att.node], goal_pt) });

    var expansions: u32 = 0;
    var reached = false;

    while (open.pop()) |cur| {
        if (closed[cur.node] != 0) continue;
        closed[cur.node] = 1;
        expansions += 1;

        if (cur.node == g_att.node) {
            reached = true;
            break;
        }

        var end_e: i32 = 0;
        var e: i32 = prm_csr_span(@intCast(cur.node), &end_e);
        while (e < end_e) : (e += 1) {
            var elen: f32 = 0.0;
            const ecol = prm_csr_edge(@intCast(e), &elen);
            const nb: usize = @intCast(ecol);
            if (closed[nb] != 0) continue;
            const tent_g = g_score[cur.node] + elen;
            if (tent_g < g_score[nb]) {
                g_score[nb] = tent_g;
                parent[nb] = @intCast(cur.node);
                const h = dist2d(roadmap.nodes[nb], goal_pt);
                if (open.len < heap_buf.len) {
                    open.push(.{ .node = @intCast(nb), .f_score = tent_g + h });
                }
            }
        }
    }

    if (!reached) {
        return .{ .found = false, .raw_cost = 0.0, .smoothed_cost = 0.0, .expansions = expansions, .waypoints = 0 };
    }

    // Reconstruct path + greedy shortcut string-pulling
    var rev = try alloc.alloc(col.Vec2, n + 2);
    var rlen: usize = 0;
    rev[rlen] = goal;
    rlen += 1;
    var cur_n: i32 = @intCast(g_att.node);
    while (cur_n >= 0) {
        rev[rlen] = roadmap.nodes[@intCast(cur_n)];
        rlen += 1;
        cur_n = parent[@intCast(cur_n)];
    }
    rev[rlen] = start;
    rlen += 1;

    // Reverse into forward order
    var path = try alloc.alloc(col.Vec2, rlen);
    for (0..rlen) |i| {
        path[i] = rev[rlen - 1 - i];
    }

    const raw_cost = s_att.dist + g_score[g_att.node] + g_att.dist;

    // Greedy string-pulling smoothing
    var smooth = try alloc.alloc(col.Vec2, rlen);
    var slen: usize = 0;
    var anchor: usize = 0;
    smooth[slen] = path[0];
    slen += 1;
    while (anchor + 1 < rlen) {
        var furthest = anchor + 1;
        var probe = rlen - 1;
        while (probe > anchor + 1) : (probe -= 1) {
            if (arena.segmentClear(path[anchor], path[probe])) {
                furthest = probe;
                break;
            }
        }
        smooth[slen] = path[furthest];
        slen += 1;
        anchor = furthest;
    }

    var smooth_cost: f32 = 0.0;
    for (0..slen - 1) |i| {
        smooth_cost += dist2d(smooth[i], smooth[i + 1]);
    }

    return .{
        .found = true,
        .raw_cost = raw_cost,
        .smoothed_cost = smooth_cost,
        .expansions = expansions,
        .waypoints = @intCast(slen),
    };
}
