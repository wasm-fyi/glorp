const std = @import("std");
const Allocator = std.mem.Allocator;
const geom = @import("geom.zig");
const Vec2 = geom.Vec2;
const PolygonShape = @import("polygons.zig").PolygonShape;

pub const Tri = struct {
    v: [3]u32,
    adj: [3]i32,
    constrained: [3]bool,
    alive: bool,
    interior: bool,
};

const BoundaryEdge = struct {
    v0: u32,
    v1: u32,
    outside_tri: i32,
    outside_edge: u2,
};

const EdgePair = struct {
    u: u32,
    w: u32,
    hint: u32,
};

pub const Triangulation = struct {
    alloc: Allocator,
    points: []Vec2,
    num_input_points: usize,
    tris: std.ArrayList(Tri),
    free_tris: std.ArrayList(u32),
    vert_tri: []i32,
    last_tri: u32,

    pub fn buildCDT(alloc: Allocator, shape: *const PolygonShape) !Triangulation {
        const n_in = shape.vertices.len;
        const points = try alloc.alloc(Vec2, n_in + 3);
        @memcpy(points[0..n_in], shape.vertices);

        const span_x = shape.max_bound.x - shape.min_bound.x;
        const span_y = shape.max_bound.y - shape.min_bound.y;
        const span = @max(@max(span_x, span_y), 1.0);
        const cx = 0.5 * (shape.min_bound.x + shape.max_bound.x);
        const cy = 0.5 * (shape.min_bound.y + shape.max_bound.y);

        // Super-triangle vertices strictly containing all input points in CCW order
        points[n_in + 0] = .{ .x = cx - 25.0 * span, .y = cy - 12.0 * span };
        points[n_in + 1] = .{ .x = cx + 25.0 * span, .y = cy - 12.0 * span };
        points[n_in + 2] = .{ .x = cx, .y = cy + 30.0 * span };

        const vert_tri = try alloc.alloc(i32, n_in + 3);
        @memset(vert_tri, 0);

        var tris = std.ArrayList(Tri).empty;
        try tris.ensureTotalCapacity(alloc, n_in * 3 + 16);
        try tris.append(alloc, .{
            .v = .{ @intCast(n_in), @intCast(n_in + 1), @intCast(n_in + 2) },
            .adj = .{ -1, -1, -1 },
            .constrained = .{ false, false, false },
            .alive = true,
            .interior = false,
        });

        var self = Triangulation{
            .alloc = alloc,
            .points = points,
            .num_input_points = n_in,
            .tris = tris,
            .free_tris = std.ArrayList(u32).empty,
            .vert_tri = vert_tri,
            .last_tri = 0,
        };

        // Scratch arrays for Bowyer-Watson cavity
        var stamp_arr = try alloc.alloc(u32, n_in * 3 + 64);
        @memset(stamp_arr, 0);
        var cur_stamp: u32 = 1;
        var cavity = std.ArrayList(u32).empty;
        var b_edges = std.ArrayList(BoundaryEdge).empty;
        var ordered_edges = std.ArrayList(BoundaryEdge).empty;
        var new_tri_ids = std.ArrayList(u32).empty;

        for (0..n_in) |pi| {
            const p_idx: u32 = @intCast(pi);
            const start_tri = self.locateContainingTriangle(p_idx);

            // Ensure stamp_arr is large enough
            if (self.tris.items.len > stamp_arr.len) {
                const new_stamps = try alloc.alloc(u32, self.tris.items.len * 2);
                @memset(new_stamps, 0);
                stamp_arr = new_stamps;
            }

            cur_stamp += 1;
            cavity.clearRetainingCapacity();
            b_edges.clearRetainingCapacity();
            ordered_edges.clearRetainingCapacity();
            new_tri_ids.clearRetainingCapacity();

            try cavity.append(alloc, start_tri);
            stamp_arr[start_tri] = cur_stamp;

            const p = self.points[p_idx];
            var q_head: usize = 0;
            while (q_head < cavity.items.len) : (q_head += 1) {
                const tid = cavity.items[q_head];
                const t = self.tris.items[tid];
                for (0..3) |e| {
                    const nb = t.adj[e];
                    if (nb < 0) continue;
                    const nb_u: u32 = @intCast(nb);
                    if (stamp_arr[nb_u] == cur_stamp) continue;
                    const nt = self.tris.items[nb_u];
                    if (!nt.alive) continue;
                    if (geom.incircle(
                        self.points[nt.v[0]],
                        self.points[nt.v[1]],
                        self.points[nt.v[2]],
                        p,
                    ) > 0.0) {
                        stamp_arr[nb_u] = cur_stamp;
                        try cavity.append(alloc, nb_u);
                    }
                }
            }

            // Extract cavity boundary edges
            for (cavity.items) |tid| {
                const t = self.tris.items[tid];
                for (0..3) |e| {
                    const nb = t.adj[e];
                    const is_outside = (nb < 0) or (stamp_arr[@intCast(nb)] != cur_stamp);
                    if (is_outside) {
                        var out_e: u2 = 0;
                        if (nb >= 0) {
                            const nt = self.tris.items[@intCast(nb)];
                            for (0..3) |ne| {
                                if (nt.adj[ne] == @as(i32, @intCast(tid))) {
                                    out_e = @intCast(ne);
                                    break;
                                }
                            }
                        }
                        try b_edges.append(alloc, .{
                            .v0 = t.v[e],
                            .v1 = t.v[(e + 1) % 3],
                            .outside_tri = nb,
                            .outside_edge = out_e,
                        });
                    }
                }
            }

            // Chain boundary edges in CCW cycle
            if (b_edges.items.len > 0) {
                try ordered_edges.append(alloc, b_edges.items[0]);
                var cur_v1 = b_edges.items[0].v1;
                while (ordered_edges.items.len < b_edges.items.len) {
                    var found = false;
                    for (b_edges.items) |be| {
                        if (be.v0 == cur_v1) {
                            try ordered_edges.append(alloc, be);
                            cur_v1 = be.v1;
                            found = true;
                            break;
                        }
                    }
                    if (!found) break;
                }
            }

            // Retire cavity triangles
            for (cavity.items) |tid| {
                self.tris.items[tid].alive = false;
                try self.free_tris.append(alloc, tid);
            }

            // Create new radial fan of triangles around p_idx
            const m = ordered_edges.items.len;
            for (0..m) |i| {
                const be = ordered_edges.items[i];
                const new_id = try self.allocTri();
                self.tris.items[new_id] = .{
                    .v = .{ be.v0, be.v1, p_idx },
                    .adj = .{ be.outside_tri, -1, -1 },
                    .constrained = .{ false, false, false },
                    .alive = true,
                    .interior = false,
                };
                if (be.outside_tri >= 0) {
                    self.tris.items[@intCast(be.outside_tri)].adj[be.outside_edge] = @intCast(new_id);
                }
                self.vert_tri[be.v0] = @intCast(new_id);
                self.vert_tri[be.v1] = @intCast(new_id);
                self.vert_tri[p_idx] = @intCast(new_id);
                try new_tri_ids.append(alloc, new_id);
            }

            // Link internal fan adjacencies
            for (0..m) |i| {
                const cur_id = new_tri_ids.items[i];
                const next_id = new_tri_ids.items[(i + 1) % m];
                const prev_id = new_tri_ids.items[(i + m - 1) % m];
                self.tris.items[cur_id].adj[1] = @intCast(next_id);
                self.tris.items[cur_id].adj[2] = @intCast(prev_id);
            }

            if (m > 0) {
                self.last_tri = new_tri_ids.items[0];
            }
        }

        // Recover constrained polygon boundary segments via Sloan edge flips
        try self.recoverConstraints(shape);

        // Classify interior triangles (inside outer contour and outside holes)
        self.classifyInterior(shape);

        return self;
    }

    fn allocTri(self: *Triangulation) !u32 {
        if (self.free_tris.items.len > 0) {
            return self.free_tris.pop().?;
        }
        const id: u32 = @intCast(self.tris.items.len);
        try self.tris.append(self.alloc, undefined);
        return id;
    }

    fn anyAliveTri(self: *const Triangulation) u32 {
        for (self.tris.items, 0..) |t, i| {
            if (t.alive) return @intCast(i);
        }
        return 0;
    }

    fn locateContainingTriangle(self: *Triangulation, p_idx: u32) u32 {
        const p = self.points[p_idx];
        var curr: u32 = self.last_tri;
        if (curr >= self.tris.items.len or !self.tris.items[curr].alive) {
            curr = self.anyAliveTri();
        }

        const max_steps = self.tris.items.len + 4;
        var steps: usize = 0;
        while (steps < max_steps) : (steps += 1) {
            const t = self.tris.items[curr];
            var moved = false;
            for (0..3) |e| {
                const a = self.points[t.v[e]];
                const b = self.points[t.v[(e + 1) % 3]];
                if (geom.orient2d(a, b, p) < 0.0) {
                    if (t.adj[e] >= 0) {
                        curr = @intCast(t.adj[e]);
                        moved = true;
                        break;
                    }
                }
            }
            if (!moved) return curr;
        }

        // Fallback linear scan if walk encountered numerical cycle
        for (self.tris.items, 0..) |t, i| {
            if (!t.alive) continue;
            if (geom.orient2d(self.points[t.v[0]], self.points[t.v[1]], p) >= 0.0 and
                geom.orient2d(self.points[t.v[1]], self.points[t.v[2]], p) >= 0.0 and
                geom.orient2d(self.points[t.v[2]], self.points[t.v[0]], p) >= 0.0)
            {
                return @intCast(i);
            }
        }
        return curr;
    }

    fn findEdgePair(self: *const Triangulation, u: u32, w: u32, hint: u32) ?struct { t1: u32, e1: u2, t2: u32, e2: u2 } {
        // Check hint triangle first
        if (hint < self.tris.items.len and self.tris.items[hint].alive) {
            const t = self.tris.items[hint];
            for (0..3) |e| {
                const a = t.v[e];
                const b = t.v[(e + 1) % 3];
                if ((a == u and b == w) or (a == w and b == u)) {
                    const nb = t.adj[e];
                    if (nb < 0) return null;
                    const t2: u32 = @intCast(nb);
                    const nt = self.tris.items[t2];
                    for (0..3) |ne| {
                        if (nt.adj[ne] == @as(i32, @intCast(hint))) {
                            return .{ .t1 = hint, .e1 = @intCast(e), .t2 = t2, .e2 = @intCast(ne) };
                        }
                    }
                }
            }
        }

        // Scan alive triangles for edge (u, w)
        for (self.tris.items, 0..) |t, ti| {
            if (!t.alive) continue;
            for (0..3) |e| {
                const a = t.v[e];
                const b = t.v[(e + 1) % 3];
                if ((a == u and b == w) or (a == w and b == u)) {
                    const nb = t.adj[e];
                    if (nb < 0) return null;
                    const t2: u32 = @intCast(nb);
                    const nt = self.tris.items[t2];
                    for (0..3) |ne| {
                        if (nt.adj[ne] == @as(i32, @intCast(ti))) {
                            return .{ .t1 = @intCast(ti), .e1 = @intCast(e), .t2 = t2, .e2 = @intCast(ne) };
                        }
                    }
                }
            }
        }
        return null;
    }

    fn flipEdge(self: *Triangulation, t1: u32, e1: u2, t2: u32, e2: u2) struct { opp1: u32, opp2: u32 } {
        const tri1 = self.tris.items[t1];
        const tri2 = self.tris.items[t2];

        const e1_u: usize = e1;
        const e2_u: usize = e2;

        const u = tri1.v[e1_u];
        const w = tri1.v[(e1_u + 1) % 3];
        const opp1 = tri1.v[(e1_u + 2) % 3];
        const opp2 = tri2.v[(e2_u + 2) % 3];

        const adj_w_opp1 = tri1.adj[(e1_u + 1) % 3];
        const c_w_opp1 = tri1.constrained[(e1_u + 1) % 3];
        const adj_opp1_u = tri1.adj[(e1_u + 2) % 3];
        const c_opp1_u = tri1.constrained[(e1_u + 2) % 3];

        const adj_u_opp2 = tri2.adj[(e2_u + 1) % 3];
        const c_u_opp2 = tri2.constrained[(e2_u + 1) % 3];
        const adj_opp2_w = tri2.adj[(e2_u + 2) % 3];
        const c_opp2_w = tri2.constrained[(e2_u + 2) % 3];

        // New tri1: (opp1, opp2, w)
        self.tris.items[t1] = .{
            .v = .{ opp1, opp2, w },
            .adj = .{ @intCast(t2), adj_opp2_w, adj_w_opp1 },
            .constrained = .{ false, c_opp2_w, c_w_opp1 },
            .alive = true,
            .interior = false,
        };

        // New tri2: (opp2, opp1, u)
        self.tris.items[t2] = .{
            .v = .{ opp2, opp1, u },
            .adj = .{ @intCast(t1), adj_opp1_u, adj_u_opp2 },
            .constrained = .{ false, c_opp1_u, c_u_opp2 },
            .alive = true,
            .interior = false,
        };

        if (adj_opp2_w >= 0) {
            const nb = &self.tris.items[@intCast(adj_opp2_w)];
            for (0..3) |k| {
                if (nb.adj[k] == @as(i32, @intCast(t2))) {
                    nb.adj[k] = @intCast(t1);
                    break;
                }
            }
        }
        if (adj_opp1_u >= 0) {
            const nb = &self.tris.items[@intCast(adj_opp1_u)];
            for (0..3) |k| {
                if (nb.adj[k] == @as(i32, @intCast(t1))) {
                    nb.adj[k] = @intCast(t2);
                    break;
                }
            }
        }

        self.vert_tri[opp1] = @intCast(t1);
        self.vert_tri[opp2] = @intCast(t1);
        self.vert_tri[w] = @intCast(t1);
        self.vert_tri[u] = @intCast(t2);

        return .{ .opp1 = opp1, .opp2 = opp2 };
    }

    fn findVertexTri(self: *Triangulation, v: u32) ?u32 {
        const hint = self.vert_tri[v];
        if (hint >= 0 and @as(usize, @intCast(hint)) < self.tris.items.len) {
            const t = self.tris.items[@intCast(hint)];
            if (t.alive and (t.v[0] == v or t.v[1] == v or t.v[2] == v)) {
                return @intCast(hint);
            }
        }
        for (self.tris.items, 0..) |t, i| {
            if (!t.alive) continue;
            if (t.v[0] == v or t.v[1] == v or t.v[2] == v) {
                self.vert_tri[v] = @intCast(i);
                return @intCast(i);
            }
        }
        return null;
    }

    fn markConstrainedEdge(self: *Triangulation, va: u32, vb: u32) bool {
        if (self.findEdgePair(va, vb, @intCast(@max(0, self.vert_tri[va])))) |ep| {
            self.tris.items[ep.t1].constrained[ep.e1] = true;
            self.tris.items[ep.t2].constrained[ep.e2] = true;
            return true;
        }
        return false;
    }

    fn recoverConstraints(self: *Triangulation, shape: *const PolygonShape) !void {
        var crossing = std.ArrayList(EdgePair).empty;
        var legalize = std.ArrayList(EdgePair).empty;

        for (shape.segments) |seg| {
            const va: u32 = @intCast(seg.a);
            const vb: u32 = @intCast(seg.b);

            if (self.markConstrainedEdge(va, vb)) continue;

            crossing.clearRetainingCapacity();
            legalize.clearRetainingCapacity();

            // Walk from va toward vb collecting crossing edges
            const start_t = self.findVertexTri(va) orelse continue;
            var cur_t: u32 = start_t;
            var cur_opp_edge: u2 = 0;

            // Find triangle in fan around va whose opposite edge intersects (va, vb)
            var found_start = false;
            var fan_steps: usize = 0;
            while (fan_steps < 256) : (fan_steps += 1) {
                const t = self.tris.items[cur_t];
                var v_pos: usize = 0;
                for (0..3) |k| {
                    if (t.v[k] == va) {
                        v_pos = k;
                        break;
                    }
                }
                const u = t.v[(v_pos + 1) % 3];
                const w = t.v[(v_pos + 2) % 3];
                const opp_e: u2 = @intCast((v_pos + 1) % 3);

                if (u == vb or w == vb) {
                    _ = self.markConstrainedEdge(va, vb);
                    found_start = true;
                    break;
                }

                if (geom.segmentsProperlyIntersect(self.points[va], self.points[vb], self.points[u], self.points[w])) {
                    try crossing.append(self.alloc, .{ .u = u, .w = w, .hint = cur_t });
                    cur_opp_edge = opp_e;
                    found_start = true;
                    break;
                }

                // Step CCW around va (edge (v_pos+2)%3 is w -> va)
                const next_nb = t.adj[(v_pos + 2) % 3];
                if (next_nb < 0) break;
                cur_t = @intCast(next_nb);
                if (cur_t == start_t) break;
            }

            if (!found_start or crossing.items.len == 0) {
                _ = self.markConstrainedEdge(va, vb);
                continue;
            }

            // Continue walking triangles across intersecting edges until reaching vb
            var walk_guard: usize = 0;
            while (walk_guard < self.tris.items.len) : (walk_guard += 1) {
                const prev_t = self.tris.items[cur_t];
                const next_i = prev_t.adj[cur_opp_edge];
                if (next_i < 0) break;
                const next_t: u32 = @intCast(next_i);
                const nt = self.tris.items[next_t];

                var entry_e: usize = 0;
                for (0..3) |k| {
                    if (nt.adj[k] == @as(i32, @intCast(cur_t))) {
                        entry_e = k;
                        break;
                    }
                }
                const u = nt.v[entry_e];
                const w = nt.v[(entry_e + 1) % 3];
                const z = nt.v[(entry_e + 2) % 3];
                if (z == vb) break;

                const e_wz: u2 = @intCast((entry_e + 1) % 3);
                const e_zu: u2 = @intCast((entry_e + 2) % 3);
                cur_t = next_t;

                if (geom.segmentsProperlyIntersect(self.points[va], self.points[vb], self.points[w], self.points[z])) {
                    try crossing.append(self.alloc, .{ .u = w, .w = z, .hint = cur_t });
                    cur_opp_edge = e_wz;
                } else if (geom.segmentsProperlyIntersect(self.points[va], self.points[vb], self.points[z], self.points[u])) {
                    try crossing.append(self.alloc, .{ .u = z, .w = u, .hint = cur_t });
                    cur_opp_edge = e_zu;
                } else {
                    break;
                }
            }

            // Sloan iterative edge-flip loop
            var q_idx: usize = 0;
            var flip_guard: usize = 0;
            const max_flips = crossing.items.len * crossing.items.len * 4 + 64;
            while (q_idx < crossing.items.len and flip_guard < max_flips) : (flip_guard += 1) {
                const item = crossing.items[q_idx];
                q_idx += 1;

                const ep = self.findEdgePair(item.u, item.w, item.hint) orelse continue;
                if (self.tris.items[ep.t1].constrained[ep.e1]) continue;

                const t1 = self.tris.items[ep.t1];
                const t2 = self.tris.items[ep.t2];
                const u = t1.v[ep.e1];
                const w = t1.v[(ep.e1 + 1) % 3];
                const opp1 = t1.v[(ep.e1 + 2) % 3];
                const opp2 = t2.v[(ep.e2 + 2) % 3];

                // Check strict convexity of quad (u, opp2, w, opp1)
                const is_convex = geom.orient2d(self.points[opp1], self.points[opp2], self.points[u]) < 0.0 and
                    geom.orient2d(self.points[opp1], self.points[opp2], self.points[w]) > 0.0;

                if (!is_convex) {
                    try crossing.append(self.alloc, item);
                    continue;
                }

                const res = self.flipEdge(ep.t1, ep.e1, ep.t2, ep.e2);
                if (geom.segmentsProperlyIntersect(self.points[va], self.points[vb], self.points[res.opp1], self.points[res.opp2])) {
                    try crossing.append(self.alloc, .{ .u = res.opp1, .w = res.opp2, .hint = ep.t1 });
                } else {
                    try legalize.append(self.alloc, .{ .u = res.opp1, .w = res.opp2, .hint = ep.t1 });
                }
            }

            _ = self.markConstrainedEdge(va, vb);

            // Lawson Delaunay legalization of newly flipped unconstrained edges
            var l_idx: usize = 0;
            var leg_guard: usize = 0;
            while (l_idx < legalize.items.len and leg_guard < 512) : (leg_guard += 1) {
                const item = legalize.items[l_idx];
                l_idx += 1;

                if ((item.u == va and item.w == vb) or (item.u == vb and item.w == va)) continue;
                const ep = self.findEdgePair(item.u, item.w, item.hint) orelse continue;
                if (self.tris.items[ep.t1].constrained[ep.e1]) continue;

                const t1 = self.tris.items[ep.t1];
                const t2 = self.tris.items[ep.t2];
                const a = t1.v[ep.e1];
                const b = t1.v[(ep.e1 + 1) % 3];
                const c = t1.v[(ep.e1 + 2) % 3];
                const d = t2.v[(ep.e2 + 2) % 3];

                if (geom.incircle(self.points[a], self.points[b], self.points[c], self.points[d]) > 0.0) {
                    _ = self.flipEdge(ep.t1, ep.e1, ep.t2, ep.e2);
                    try legalize.append(self.alloc, .{ .u = a, .w = d, .hint = ep.t2 });
                    try legalize.append(self.alloc, .{ .u = d, .w = b, .hint = ep.t1 });
                    try legalize.append(self.alloc, .{ .u = b, .w = c, .hint = ep.t1 });
                    try legalize.append(self.alloc, .{ .u = c, .w = a, .hint = ep.t2 });
                }
            }
        }
    }

    fn classifyInterior(self: *Triangulation, shape: *const PolygonShape) void {
        const n_in: u32 = @intCast(self.num_input_points);

        // Batch evaluate triangle centroids in 4-wide SIMD where possible
        var alive_indices: [1024]u32 = undefined;
        var count: usize = 0;

        for (self.tris.items, 0..) |*t, idx| {
            if (!t.alive) continue;
            if (t.v[0] >= n_in or t.v[1] >= n_in or t.v[2] >= n_in) {
                t.interior = false;
                continue;
            }
            if (count < alive_indices.len) {
                alive_indices[count] = @intCast(idx);
                count += 1;
            } else {
                const c = Vec2{
                    .x = (self.points[t.v[0]].x + self.points[t.v[1]].x + self.points[t.v[2]].x) / 3.0,
                    .y = (self.points[t.v[0]].y + self.points[t.v[1]].y + self.points[t.v[2]].y) / 3.0,
                };
                t.interior = shape.containsPoint(c);
            }
        }

        const third: geom.F64x4 = @splat(1.0 / 3.0);
        var i: usize = 0;
        while (i + 4 <= count) : (i += 4) {
            var ax: geom.F64x4 = undefined;
            var ay: geom.F64x4 = undefined;
            var bx: geom.F64x4 = undefined;
            var by: geom.F64x4 = undefined;
            var cx: geom.F64x4 = undefined;
            var cy: geom.F64x4 = undefined;

            inline for (0..4) |k| {
                const t = self.tris.items[alive_indices[i + k]];
                ax[k] = self.points[t.v[0]].x;
                ay[k] = self.points[t.v[0]].y;
                bx[k] = self.points[t.v[1]].x;
                by[k] = self.points[t.v[1]].y;
                cx[k] = self.points[t.v[2]].x;
                cy[k] = self.points[t.v[2]].y;
            }

            const mx = (ax + bx + cx) * third;
            const my = (ay + by + cy) * third;
            const area_x2 = geom.batchOrient2d4(ax, ay, bx, by, cx, cy);

            inline for (0..4) |k| {
                const t = &self.tris.items[alive_indices[i + k]];
                if (area_x2[k] > 0.0) {
                    t.interior = shape.containsPoint(.{ .x = mx[k], .y = my[k] });
                } else {
                    t.interior = false;
                }
            }
        }

        while (i < count) : (i += 1) {
            const t = &self.tris.items[alive_indices[i]];
            const c = Vec2{
                .x = (self.points[t.v[0]].x + self.points[t.v[1]].x + self.points[t.v[2]].x) / 3.0,
                .y = (self.points[t.v[0]].y + self.points[t.v[1]].y + self.points[t.v[2]].y) / 3.0,
            };
            t.interior = shape.containsPoint(c);
        }
    }
};
