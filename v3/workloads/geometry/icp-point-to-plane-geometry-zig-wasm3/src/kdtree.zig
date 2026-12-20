const std = @import("std");

pub const PointNormal = struct {
    pos: [3]f64,
    normal: [3]f64,
};

const KdNode = struct {
    pt_idx: u32,
    axis: u8,
    left: i32,
    right: i32,
};

pub const KdTree = struct {
    nodes: []KdNode,
    points: []const PointNormal,
    root: i32,

    pub fn build(allocator: std.mem.Allocator, pts: []const PointNormal) !KdTree {
        const n = pts.len;
        const nodes = try allocator.alloc(KdNode, n);
        const indices = try allocator.alloc(u32, n);
        for (0..n) |i| indices[i] = @intCast(i);

        var next_node: i32 = 0;
        const root = buildRec(pts, indices, nodes, &next_node, 0, n, 0);
        return .{
            .nodes = nodes,
            .points = pts,
            .root = root,
        };
    }

    fn buildRec(
        pts: []const PointNormal,
        indices: []u32,
        nodes: []KdNode,
        next_node: *i32,
        lo: usize,
        hi: usize,
        depth: usize,
    ) i32 {
        if (lo >= hi) return -1;
        const axis: u8 = @intCast(depth % 3);
        const slice = indices[lo..hi];
        const SortCtx = struct {
            pts: []const PointNormal,
            axis: u8,
            fn lessThan(ctx: @This(), a: u32, b: u32) bool {
                return ctx.pts[a].pos[ctx.axis] < ctx.pts[b].pos[ctx.axis];
            }
        };
        std.sort.pdq(u32, slice, SortCtx{ .pts = pts, .axis = axis }, SortCtx.lessThan);

        const mid = lo + (hi - lo) / 2;
        const node_id = next_node.*;
        next_node.* += 1;

        const left = buildRec(pts, indices, nodes, next_node, lo, mid, depth + 1);
        const right = buildRec(pts, indices, nodes, next_node, mid + 1, hi, depth + 1);
        nodes[@intCast(node_id)] = .{
            .pt_idx = indices[mid],
            .axis = axis,
            .left = left,
            .right = right,
        };
        return node_id;
    }

    pub const Nearest = struct {
        pt_idx: u32,
        dist2: f64,
    };

    pub fn nearest(self: *const KdTree, query: [3]f64) Nearest {
        var best_idx: u32 = 0;
        var best_d2: f64 = std.math.inf(f64);
        self.searchRec(self.root, query, &best_idx, &best_d2);
        return .{ .pt_idx = best_idx, .dist2 = best_d2 };
    }

    fn searchRec(
        self: *const KdTree,
        node_id: i32,
        q: [3]f64,
        best_idx: *u32,
        best_d2: *f64,
    ) void {
        if (node_id < 0) return;
        const node = self.nodes[@intCast(node_id)];
        const p = self.points[node.pt_idx].pos;
        const dx = q[0] - p[0];
        const dy = q[1] - p[1];
        const dz = q[2] - p[2];
        const d2 = dx * dx + dy * dy + dz * dz;
        if (d2 < best_d2.*) {
            best_d2.* = d2;
            best_idx.* = node.pt_idx;
        }

        const diff = q[node.axis] - p[node.axis];
        const near_child = if (diff <= 0.0) node.left else node.right;
        const far_child = if (diff <= 0.0) node.right else node.left;

        self.searchRec(near_child, q, best_idx, best_d2);
        if (diff * diff < best_d2.*) {
            self.searchRec(far_child, q, best_idx, best_d2);
        }
    }
};
