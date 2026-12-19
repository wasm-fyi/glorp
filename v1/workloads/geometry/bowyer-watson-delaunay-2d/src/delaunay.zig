const std = @import("std");
const pred = @import("predicates.zig");

pub const Point = pred.Point;
pub const Circumcircle = pred.Circumcircle;

pub const Triangle = struct {
    v: [3]u32,
    cc: Circumcircle,
    alive: bool,
};

pub const Edge = struct {
    a: u32,
    b: u32,

    pub fn canonical(u: u32, v: u32) Edge {
        return if (u < v) .{ .a = u, .b = v } else .{ .a = v, .b = u };
    }

    pub fn eql(self: Edge, other: Edge) bool {
        return self.a == other.a and self.b == other.b;
    }
};

pub const CavityEdge = struct {
    a: u32,
    b: u32,
    dup: bool,
};

pub const DelaunayMesh = struct {
    points: std.ArrayListUnmanaged(Point) = .empty,
    triangles: std.ArrayListUnmanaged(Triangle) = .empty,
    bad_indices: std.ArrayListUnmanaged(u32) = .empty,
    cavity_edges: std.ArrayListUnmanaged(CavityEdge) = .empty,
    free_slots: std.ArrayListUnmanaged(u32) = .empty,
    num_input: u32 = 0,

    pub fn reset(self: *DelaunayMesh) void {
        self.points = .empty;
        self.triangles = .empty;
        self.bad_indices = .empty;
        self.cavity_edges = .empty;
        self.free_slots = .empty;
        self.num_input = 0;
    }

    fn addTriangle(self: *DelaunayMesh, alloc: std.mem.Allocator, a_in: u32, b_in: u32, c_in: u32) !void {
        var a = a_in;
        var b = b_in;
        const c = c_in;
        if (pred.orient2d(self.points.items[a], self.points.items[b], self.points.items[c]) < 0) {
            const tmp = a;
            a = b;
            b = tmp;
        }
        const cc = pred.computeCircumcircle(self.points.items[a], self.points.items[b], self.points.items[c]);
        const tri = Triangle{
            .v = .{ a, b, c },
            .cc = cc,
            .alive = true,
        };
        if (self.free_slots.items.len > 0) {
            const slot = self.free_slots.pop().?;
            self.triangles.items[slot] = tri;
        } else {
            try self.triangles.append(alloc, tri);
        }
    }

    fn pointInCircumcircle(self: *const DelaunayMesh, tri: *const Triangle, p: Point) bool {
        // Fast bounding reject using stored circumcircle table before exact i128 determinant
        const dx = p.x - tri.cc.cx;
        const dy = p.y - tri.cc.cy;
        const dist2 = dx * dx + dy * dy;
        if (dist2 > tri.cc.r2 * 1.000001 + 1.0) {
            return false;
        }
        const pa = self.points.items[tri.v[0]];
        const pb = self.points.items[tri.v[1]];
        const pc = self.points.items[tri.v[2]];
        return pred.inCircleExact(pa, pb, pc, p) > 0;
    }

    fn addOrCancelCavityEdge(self: *DelaunayMesh, alloc: std.mem.Allocator, u: u32, v: u32) !void {
        for (self.cavity_edges.items) |*ce| {
            if ((ce.a == u and ce.b == v) or (ce.a == v and ce.b == u)) {
                ce.dup = true;
                return;
            }
        }
        try self.cavity_edges.append(alloc, .{ .a = u, .b = v, .dup = false });
    }

    pub fn triangulate(self: *DelaunayMesh, alloc: std.mem.Allocator, input_pts: []const Point) !void {
        self.reset();
        if (input_pts.len < 3) return;

        self.num_input = @intCast(input_pts.len);
        try self.points.ensureTotalCapacity(alloc, input_pts.len + 3);
        try self.points.appendSlice(alloc, input_pts);

        // Sort input points in Morton Z-order for spatial locality
        std.sort.pdq(Point, self.points.items[0..self.num_input], {}, struct {
            fn lessThan(_: void, a: Point, b: Point) bool {
                if (a.morton != b.morton) return a.morton < b.morton;
                if (a.ix != b.ix) return a.ix < b.ix;
                return a.iy < b.iy;
            }
        }.lessThan);

        // Compute bounding box and construct enclosing super-triangle
        var min_x = self.points.items[0].ix;
        var max_x = min_x;
        var min_y = self.points.items[0].iy;
        var max_y = min_y;
        for (self.points.items[0..self.num_input]) |pt| {
            if (pt.ix < min_x) min_x = pt.ix;
            if (pt.ix > max_x) max_x = pt.ix;
            if (pt.iy < min_y) min_y = pt.iy;
            if (pt.iy > max_y) max_y = pt.iy;
        }
        const dx = @max(@as(i64, 16), max_x - min_x);
        const dy = @max(@as(i64, 16), max_y - min_y);
        const dmax = @max(dx, dy);
        const mid_x = @divTrunc(min_x + max_x, 2);
        const mid_y = @divTrunc(min_y + max_y, 2);

        const s0 = Point.init(mid_x - 20 * dmax, mid_y - dmax);
        const s1 = Point.init(mid_x, mid_y + 20 * dmax);
        const s2 = Point.init(mid_x + 20 * dmax, mid_y - dmax);
        const st0: u32 = self.num_input;
        const st1: u32 = self.num_input + 1;
        const st2: u32 = self.num_input + 2;
        try self.points.append(alloc, s0);
        try self.points.append(alloc, s1);
        try self.points.append(alloc, s2);

        try self.addTriangle(alloc, st0, st1, st2);

        // Incremental Bowyer-Watson point insertion
        for (0..self.num_input) |pi| {
            const p_idx: u32 = @intCast(pi);
            const p = self.points.items[p_idx];
            self.bad_indices.clearRetainingCapacity();
            self.cavity_edges.clearRetainingCapacity();

            for (self.triangles.items, 0..) |*tri, ti| {
                if (!tri.alive) continue;
                if (self.pointInCircumcircle(tri, p)) {
                    try self.bad_indices.append(alloc, @intCast(ti));
                }
            }

            for (self.bad_indices.items) |ti| {
                const tri = &self.triangles.items[ti];
                try self.addOrCancelCavityEdge(alloc, tri.v[0], tri.v[1]);
                try self.addOrCancelCavityEdge(alloc, tri.v[1], tri.v[2]);
                try self.addOrCancelCavityEdge(alloc, tri.v[2], tri.v[0]);
                tri.alive = false;
                try self.free_slots.append(alloc, ti);
            }

            for (self.cavity_edges.items) |ce| {
                if (ce.dup) continue;
                try self.addTriangle(alloc, ce.a, ce.b, p_idx);
            }
        }

        // Remove triangles incident to any super-triangle vertex
        for (self.triangles.items) |*tri| {
            if (!tri.alive) continue;
            if (tri.v[0] >= self.num_input or tri.v[1] >= self.num_input or tri.v[2] >= self.num_input) {
                tri.alive = false;
            }
        }
    }

    pub fn verifyDelaunayAndEuler(self: *const DelaunayMesh, alloc: std.mem.Allocator) !bool {
        var face_count: usize = 0;
        var edge_list: std.ArrayListUnmanaged(Edge) = .empty;
        defer edge_list.deinit(alloc);

        for (self.triangles.items) |tri| {
            if (!tri.alive) continue;
            face_count += 1;

            const pa = self.points.items[tri.v[0]];
            const pb = self.points.items[tri.v[1]];
            const pc = self.points.items[tri.v[2]];
            if (pred.orient2d(pa, pb, pc) <= 0) return false;

            // Empty circumcircle check against all input vertices
            for (self.points.items[0..self.num_input], 0..) |q, qi| {
                if (qi == tri.v[0] or qi == tri.v[1] or qi == tri.v[2]) continue;
                if (pred.inCircleExact(pa, pb, pc, q) > 0) return false;
            }

            try edge_list.append(alloc, Edge.canonical(tri.v[0], tri.v[1]));
            try edge_list.append(alloc, Edge.canonical(tri.v[1], tri.v[2]));
            try edge_list.append(alloc, Edge.canonical(tri.v[2], tri.v[0]));
        }

        if (face_count == 0) return false;

        std.sort.pdq(Edge, edge_list.items, {}, struct {
            fn lessThan(_: void, e1: Edge, e2: Edge) bool {
                if (e1.a != e2.a) return e1.a < e2.a;
                return e1.b < e2.b;
            }
        }.lessThan);

        var unique_edges: usize = 1;
        for (1..edge_list.items.len) |i| {
            if (!edge_list.items[i].eql(edge_list.items[i - 1])) {
                unique_edges += 1;
            }
        }

        // Planar Euler formula for bounded triangulated polygon: V - E + F = 1
        const v_count: isize = @intCast(self.num_input);
        const e_count: isize = @intCast(unique_edges);
        const f_count: isize = @intCast(face_count);
        return (v_count - e_count + f_count) == 1;
    }
};
