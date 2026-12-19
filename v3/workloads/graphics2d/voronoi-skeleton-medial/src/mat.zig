const std = @import("std");
const math = std.math;
const Allocator = std.mem.Allocator;
const geom = @import("geom.zig");
const Vec2 = geom.Vec2;
const PolygonShape = @import("polygons.zig").PolygonShape;
const Triangulation = @import("delaunay.zig").Triangulation;

pub const MatVertex = struct {
    tri_idx: u32,
    pos: Vec2,
    radius: f64,
    degree: u32,
    active: bool,
    head_adj: i32,
};

pub const MatArc = struct {
    u: u32,
    v: u32,
    site_p: u32,
    site_q: u32,
    arc_len: f64,
    chord_len: f64,
    geodesic_len: f64,
    chord_geodesic_ratio: f64,
    lambda_val: f64,
    object_angle: f64,
    active: bool,
};

pub const AdjNode = struct {
    to: u32,
    arc_idx: u32,
    next: i32,
};

pub const MatStats = struct {
    raw_vertices: u32,
    raw_arcs: u32,
    pruned_vertices: u32,
    pruned_arcs: u32,
    components_before: u32,
    components_after: u32,
    total_skeleton_len: f64,
    max_inscribed_radius: f64,
    mean_inscribed_radius: f64,
};

pub const MedialAxis = struct {
    verts: []MatVertex,
    arcs: []MatArc,
    adj_nodes: []AdjNode,
    stats: MatStats,

    pub fn extractAndPrune(
        alloc: Allocator,
        shape: *const PolygonShape,
        cdt: *const Triangulation,
    ) !MedialAxis {
        const tri_to_mat = try alloc.alloc(i32, cdt.tris.items.len);
        @memset(tri_to_mat, -1);

        var vert_count: usize = 0;
        for (cdt.tris.items, 0..) |t, ti| {
            if (t.alive and t.interior) {
                tri_to_mat[ti] = @intCast(vert_count);
                vert_count += 1;
            }
        }

        const verts = try alloc.alloc(MatVertex, vert_count);
        for (cdt.tris.items, 0..) |t, ti| {
            const vid = tri_to_mat[ti];
            if (vid < 0) continue;
            const p0 = cdt.points[t.v[0]];
            const p1 = cdt.points[t.v[1]];
            const p2 = cdt.points[t.v[2]];
            const cc = geom.circumcircle(p0, p1, p2) orelse geom.Circumcircle{
                .center = .{
                    .x = (p0.x + p1.x + p2.x) / 3.0,
                    .y = (p0.y + p1.y + p2.y) / 3.0,
                },
                .radius_sq = 0.0,
                .radius = 0.0,
            };
            verts[@intCast(vid)] = .{
                .tri_idx = @intCast(ti),
                .pos = cc.center,
                .radius = cc.radius,
                .degree = 0,
                .active = true,
                .head_adj = -1,
            };
        }

        // Collect undirected MAT arcs across shared non-constrained interior triangle edges
        var arc_list = std.ArrayList(MatArc).empty;
        for (cdt.tris.items, 0..) |t, ti| {
            const u_id = tri_to_mat[ti];
            if (u_id < 0) continue;
            for (0..3) |e| {
                if (t.constrained[e]) continue;
                const nb = t.adj[e];
                if (nb < 0) continue;
                const nb_u: usize = @intCast(nb);
                if (nb_u <= ti) continue;
                const v_id = tri_to_mat[nb_u];
                if (v_id < 0) continue;

                const sp = t.v[e];
                const sq = t.v[(e + 1) % 3];
                const pu = verts[@intCast(u_id)].pos;
                const pv = verts[@intCast(v_id)].pos;
                const pp = cdt.points[sp];
                const pq = cdt.points[sq];

                const arc_len = pu.dist(pv);
                const chord_len = pp.dist(pq);
                const geo_len = shape.boundaryGeodesic(sp, sq);
                const ratio = if (math.isFinite(geo_len) and geo_len > 1.0e-9)
                    chord_len / geo_len
                else
                    0.0;

                try arc_list.append(alloc, .{
                    .u = @intCast(u_id),
                    .v = @intCast(v_id),
                    .site_p = sp,
                    .site_q = sq,
                    .arc_len = arc_len,
                    .chord_len = chord_len,
                    .geodesic_len = geo_len,
                    .chord_geodesic_ratio = ratio,
                    .lambda_val = 0.5 * chord_len,
                    .object_angle = 0.0,
                    .active = true,
                });
            }
        }

        const arcs = try arc_list.toOwnedSlice(alloc);

        // Batch evaluate object angles 2*theta via @Vector(4, f64) SIMD
        var ai: usize = 0;
        while (ai + 4 <= arcs.len) : (ai += 4) {
            var mx: geom.F64x4 = undefined;
            var my: geom.F64x4 = undefined;
            var px: geom.F64x4 = undefined;
            var py: geom.F64x4 = undefined;
            var qx: geom.F64x4 = undefined;
            var qy: geom.F64x4 = undefined;

            inline for (0..4) |k| {
                const a = arcs[ai + k];
                const mid = verts[a.u].pos.mid(verts[a.v].pos);
                const sp = cdt.points[a.site_p];
                const sq = cdt.points[a.site_q];
                mx[k] = mid.x;
                my[k] = mid.y;
                px[k] = sp.x;
                py[k] = sp.y;
                qx[k] = sq.x;
                qy[k] = sq.y;
            }

            const cos_vals = geom.batchObjectAngleCos4(mx, my, px, py, qx, qy);
            inline for (0..4) |k| {
                arcs[ai + k].object_angle = math.acos(cos_vals[k]);
            }
        }
        while (ai < arcs.len) : (ai += 1) {
            const a = &arcs[ai];
            const mid = verts[a.u].pos.mid(verts[a.v].pos);
            const sp = cdt.points[a.site_p];
            const sq = cdt.points[a.site_q];
            const u_vec = sp.sub(mid);
            const v_vec = sq.sub(mid);
            const denom = @sqrt(u_vec.dot(u_vec) * v_vec.dot(v_vec));
            const cos_v = if (denom > 1.0e-18)
                @max(-1.0, @min(1.0, u_vec.dot(v_vec) / denom))
            else
                1.0;
            a.object_angle = math.acos(cos_v);
        }

        // Build adjacency list
        const adj_nodes = try alloc.alloc(AdjNode, arcs.len * 2);
        for (arcs, 0..) |a, idx| {
            const n0 = idx * 2;
            adj_nodes[n0] = .{
                .to = a.v,
                .arc_idx = @intCast(idx),
                .next = verts[a.u].head_adj,
            };
            verts[a.u].head_adj = @intCast(n0);
            verts[a.u].degree += 1;

            const n1 = idx * 2 + 1;
            adj_nodes[n1] = .{
                .to = a.u,
                .arc_idx = @intCast(idx),
                .next = verts[a.v].head_adj,
            };
            verts[a.v].head_adj = @intCast(n1);
            verts[a.v].degree += 1;
        }

        const visited = try alloc.alloc(bool, vert_count);
        const bfs_q = try alloc.alloc(u32, vert_count);
        const comp_before = countComponents(verts, arcs, adj_nodes, visited, bfs_q);

        // Iterative topology-preserving degree-1 leaf pruning
        var leaf_queue = std.ArrayList(u32).empty;
        for (verts, 0..) |v, idx| {
            if (v.active and v.degree == 1) {
                try leaf_queue.append(alloc, @intCast(idx));
            }
        }

        var active_vert_count: usize = vert_count;
        var active_arc_count: usize = arcs.len;
        var lq_head: usize = 0;

        while (lq_head < leaf_queue.items.len and active_vert_count > 1) : (lq_head += 1) {
            const u = leaf_queue.items[lq_head];
            if (!verts[u].active or verts[u].degree != 1) continue;

            // Locate single active incident arc
            var found_arc: ?u32 = null;
            var found_neighbor: u32 = 0;
            var cur = verts[u].head_adj;
            while (cur >= 0) {
                const node = adj_nodes[@intCast(cur)];
                if (arcs[node.arc_idx].active) {
                    found_arc = node.arc_idx;
                    found_neighbor = node.to;
                    break;
                }
                cur = node.next;
            }
            const arc_idx = found_arc orelse continue;
            const w = found_neighbor;
            if (!verts[w].active) continue;

            const arc = &arcs[arc_idx];
            const prune_by_angle = arc.object_angle < shape.min_angle_rad;
            const prune_by_lambda = (arc.lambda_val < shape.min_lambda) and
                (arc.chord_geodesic_ratio > shape.max_chord_geodesic_ratio);

            if (prune_by_angle or prune_by_lambda) {
                verts[u].active = false;
                verts[u].degree = 0;
                arc.active = false;
                active_vert_count -= 1;
                active_arc_count -= 1;

                if (verts[w].degree > 0) {
                    verts[w].degree -= 1;
                }
                if (verts[w].active and verts[w].degree == 1) {
                    try leaf_queue.append(alloc, w);
                }
            }
        }

        const comp_after = countComponents(verts, arcs, adj_nodes, visited, bfs_q);

        var total_len: f64 = 0.0;
        for (arcs) |a| {
            if (a.active) total_len += a.arc_len;
        }

        var max_r: f64 = 0.0;
        var sum_r: f64 = 0.0;
        var active_r_cnt: usize = 0;
        for (verts) |v| {
            if (!v.active) continue;
            if (v.radius > max_r) max_r = v.radius;
            sum_r += v.radius;
            active_r_cnt += 1;
        }
        const mean_r = if (active_r_cnt > 0) sum_r / @as(f64, @floatFromInt(active_r_cnt)) else 0.0;

        return .{
            .verts = verts,
            .arcs = arcs,
            .adj_nodes = adj_nodes,
            .stats = .{
                .raw_vertices = @intCast(vert_count),
                .raw_arcs = @intCast(arcs.len),
                .pruned_vertices = @intCast(active_vert_count),
                .pruned_arcs = @intCast(active_arc_count),
                .components_before = comp_before,
                .components_after = comp_after,
                .total_skeleton_len = total_len,
                .max_inscribed_radius = max_r,
                .mean_inscribed_radius = mean_r,
            },
        };
    }

    fn countComponents(
        verts: []const MatVertex,
        arcs: []const MatArc,
        adj_nodes: []const AdjNode,
        visited: []bool,
        bfs_q: []u32,
    ) u32 {
        @memset(visited, false);
        var comps: u32 = 0;
        for (verts, 0..) |v, start| {
            if (!v.active or visited[start]) continue;
            comps += 1;
            var head: usize = 0;
            var tail: usize = 0;
            bfs_q[tail] = @intCast(start);
            tail += 1;
            visited[start] = true;
            while (head < tail) : (head += 1) {
                const u = bfs_q[head];
                var cur = verts[u].head_adj;
                while (cur >= 0) {
                    const node = adj_nodes[@intCast(cur)];
                    if (arcs[node.arc_idx].active and verts[node.to].active and !visited[node.to]) {
                        visited[node.to] = true;
                        bfs_q[tail] = node.to;
                        tail += 1;
                    }
                    cur = node.next;
                }
            }
        }
        return comps;
    }
};
