const std = @import("std");
const pred = @import("predicates.zig");
const hilbert = @import("hilbert.zig");

const Vec3 = pred.Vec3;
const F64x2 = @Vector(2, f64);
const F64x4 = @Vector(4, f64);

pub const NO_NEIGHBOR: u32 = 0xFFFF_FFFF;

/// For a positively-oriented tet (v0, v1, v2, v3) with orient3d(v0, v1, v2, v3) > 0,
/// FACE_VERTS[f] gives the 3 vertices of the face opposite local vertex f such that
/// orient3d(a, b, c, v_f) == orient3d(v0, v1, v2, v3) > 0 (all 4 permutations are even).
pub const FACE_VERTS = [4][3]u2{
    .{ 1, 3, 2 }, // face 0 opposite v0
    .{ 0, 2, 3 }, // face 1 opposite v1
    .{ 0, 3, 1 }, // face 2 opposite v2
    .{ 0, 1, 2 }, // face 3 opposite v3
};

pub const Tet = struct {
    v: [4]u32,
    n: [4]u32,
    alive: bool,
    mark: u32,
};

const BoundaryFace = struct {
    a: u32,
    b: u32,
    c: u32,
    outside_tet: u32,
    outside_face: u8,
};

const EdgeEntry = struct {
    u: u32,
    v: u32,
    tet: u32,
    face: u8,
    epoch: u32,
};

pub const MeshMetrics = struct {
    num_points: u32,
    total_tets_with_super: u32,
    hull_tets: u32,
    super_vol_err: f64,
    hull_volume: f64,
    mean_radius_edge: f64,
    min_dihedral_rad: f64,
    total_walk_steps: u64,
    stats: pred.PredicateStats,
};

pub const Delaunay3D = struct {
    pts: []Vec3,
    tets: []Tet,
    tet_count: usize,
    free_stack: []u32,
    free_top: usize,
    last_tet: u32,
    cur_mark: u32,
    stats: pred.PredicateStats,
    total_walk_steps: u64,

    // Scratch buffers for cavity BFS & face stitching (allocated once in Memory64)
    cavity: []u32,
    bfs_queue: []u32,
    bfaces: []BoundaryFace,
    new_tets: []u32,
    edge_ht: []EdgeEntry,
    edge_epoch: u32,

    const EDGE_HT_MASK: usize = 8191; // 8192 slots

    pub fn init(alloc: std.mem.Allocator, input_pts: []const Vec3) !Delaunay3D {
        const n_in = input_pts.len;
        const total_pts = n_in + 4;
        const pts = try alloc.alloc(Vec3, total_pts);

        // Compute bounding box of input points to size the super-tetrahedron cleanly
        var min_p = input_pts[0];
        var max_p = input_pts[0];
        for (input_pts[1..]) |p| {
            if (p.x < min_p.x) min_p.x = p.x;
            if (p.y < min_p.y) min_p.y = p.y;
            if (p.z < min_p.z) min_p.z = p.z;
            if (p.x > max_p.x) max_p.x = p.x;
            if (p.y > max_p.y) max_p.y = p.y;
            if (p.z > max_p.z) max_p.z = p.z;
        }
        const cx = 0.5 * (min_p.x + max_p.x);
        const cy = 0.5 * (min_p.y + max_p.y);
        const cz = 0.5 * (min_p.z + max_p.z);
        const span = @max(@max(max_p.x - min_p.x, max_p.y - min_p.y), @max(max_p.z - min_p.z, 1.0));
        const m = span * 64.0;

        // 4 super-vertices at indices 0..3 with orient3d(s0, s1, s2, s3) = +64*m^3 > 0
        pts[0] = Vec3.init(cx - m, cy - m, cz - m);
        pts[1] = Vec3.init(cx - m, cy + 3.0 * m, cz - m);
        pts[2] = Vec3.init(cx + 3.0 * m, cy - m, cz - m);
        pts[3] = Vec3.init(cx - m, cy - m, cz + 3.0 * m);
        @memcpy(pts[4..], input_pts);

        // Capacity for tets: ~12 * n_in + 1024 is plenty for 3D Delaunay
        const max_tets = n_in * 14 + 2048;
        const tets = try alloc.alloc(Tet, max_tets);
        const free_stack = try alloc.alloc(u32, max_tets);

        tets[0] = .{
            .v = .{ 0, 1, 2, 3 },
            .n = .{ NO_NEIGHBOR, NO_NEIGHBOR, NO_NEIGHBOR, NO_NEIGHBOR },
            .alive = true,
            .mark = 0,
        };

        const edge_ht = try alloc.alloc(EdgeEntry, EDGE_HT_MASK + 1);
        for (edge_ht) |*e| e.epoch = 0;

        return .{
            .pts = pts,
            .tets = tets,
            .tet_count = 1,
            .free_stack = free_stack,
            .free_top = 0,
            .last_tet = 0,
            .cur_mark = 0,
            .stats = .{},
            .total_walk_steps = 0,
            .cavity = try alloc.alloc(u32, 4096),
            .bfs_queue = try alloc.alloc(u32, 4096),
            .bfaces = try alloc.alloc(BoundaryFace, 4096),
            .new_tets = try alloc.alloc(u32, 4096),
            .edge_ht = edge_ht,
            .edge_epoch = 0,
        };
    }

    inline fn allocTet(self: *Delaunay3D) !u32 {
        if (self.free_top > 0) {
            self.free_top -= 1;
            return self.free_stack[self.free_top];
        }
        if (self.tet_count >= self.tets.len) return error.OutOfTetPool;
        const id: u32 = @intCast(self.tet_count);
        self.tet_count += 1;
        return id;
    }

    inline fn freeTet(self: *Delaunay3D, tid: u32) void {
        self.tets[tid].alive = false;
        self.free_stack[self.free_top] = tid;
        self.free_top += 1;
    }

    inline fn findFaceOpposite(t: *const Tet, a: u32, b: u32, c: u32) u8 {
        inline for (0..4) |f| {
            const v = t.v[f];
            if (v != a and v != b and v != c) return @intCast(f);
        }
        return 0;
    }

    /// Visibility walk point-location starting from `last_tet`.
    fn locatePoint(self: *Delaunay3D, pid: u32) !u32 {
        const p = self.pts[pid];
        var cur = self.last_tet;
        if (!self.tets[cur].alive) {
            for (0..self.tet_count) |i| {
                if (self.tets[i].alive) {
                    cur = @intCast(i);
                    break;
                }
            }
        }

        // Visibility walk with rotating start face to prevent cycles
        var steps: usize = 0;
        const max_steps: usize = self.tet_count + 64;
        while (steps < max_steps) : (steps += 1) {
            self.total_walk_steps += 1;
            const t = &self.tets[cur];
            var moved = false;
            const f0 = @as(usize, steps & 3);
            for (0..4) |k| {
                const f = (f0 + k) & 3;
                const fv = FACE_VERTS[f];
                const o = pred.orient3d(
                    self.pts[t.v[fv[0]]],
                    self.pts[t.v[fv[1]]],
                    self.pts[t.v[fv[2]]],
                    p,
                    &self.stats,
                );
                if (o < 0.0) {
                    const nb = t.n[f];
                    if (nb != NO_NEIGHBOR and self.tets[nb].alive) {
                        cur = nb;
                        moved = true;
                        break;
                    }
                }
            }
            if (!moved) return cur;
        }

        // Fallback exact scan if walk ever cycled
        for (0..self.tet_count) |i| {
            const t = &self.tets[i];
            if (!t.alive) continue;
            var inside = true;
            inline for (0..4) |f| {
                const fv = FACE_VERTS[f];
                if (pred.orient3d(self.pts[t.v[fv[0]]], self.pts[t.v[fv[1]]], self.pts[t.v[fv[2]]], p, &self.stats) < 0.0) {
                    inside = false;
                }
            }
            if (inside) return @intCast(i);
        }
        return error.LocateFailed;
    }

    inline fn hashEdge(u: u32, v: u32) usize {
        const key: u64 = (@as(u64, u) << 32) | @as(u64, v);
        return @intCast((key *% 0x9E3779B97F4A7C15) >> 51);
    }

    fn insertEdgeAndStitch(self: *Delaunay3D, u: u32, v: u32, tid: u32, face: u8) void {
        // First look for reversed edge (v, u) in open-addressed hash table
        var idx = hashEdge(v, u) & EDGE_HT_MASK;
        while (true) {
            const ent = &self.edge_ht[idx];
            if (ent.epoch != self.edge_epoch) break;
            if (ent.u == v and ent.v == u) {
                // Found sibling new tetrahedron! Link both directions.
                self.tets[tid].n[face] = ent.tet;
                self.tets[ent.tet].n[ent.face] = tid;
                return;
            }
            idx = (idx + 1) & EDGE_HT_MASK;
        }
        // Not seen yet: insert directed edge (u, v)
        var ins = hashEdge(u, v) & EDGE_HT_MASK;
        while (self.edge_ht[ins].epoch == self.edge_epoch) {
            ins = (ins + 1) & EDGE_HT_MASK;
        }
        self.edge_ht[ins] = .{
            .u = u,
            .v = v,
            .tet = tid,
            .face = face,
            .epoch = self.edge_epoch,
        };
    }

    /// Insert point `pid` using exact Bowyer-Watson with cavity star-shapedness check.
    pub fn insertPoint(self: *Delaunay3D, pid: u32) !void {
        const loc = try self.locatePoint(pid);

        self.cur_mark += 2;
        const in_cav_mark = self.cur_mark;
        const visited_mark = self.cur_mark - 1;

        var cav_len: usize = 0;
        var q_head: usize = 0;
        var q_tail: usize = 0;

        self.tets[loc].mark = in_cav_mark;
        self.cavity[cav_len] = loc;
        cav_len += 1;
        self.bfs_queue[q_tail] = loc;
        q_tail += 1;

        // BFS to find all tetrahedra whose circumsphere contains `pid` (exact Shewchuk + SoS)
        while (q_head < q_tail) {
            const tid = self.bfs_queue[q_head];
            q_head += 1;
            const t = &self.tets[tid];
            inline for (0..4) |f| {
                const nb = t.n[f];
                if (nb != NO_NEIGHBOR and self.tets[nb].alive) {
                    const nt = &self.tets[nb];
                    if (nt.mark != in_cav_mark and nt.mark != visited_mark) {
                        if (pred.insphereSoS(self.pts, nt.v[0], nt.v[1], nt.v[2], nt.v[3], pid, &self.stats) > 0) {
                            nt.mark = in_cav_mark;
                            if (cav_len >= self.cavity.len) return error.CavityOverflow;
                            self.cavity[cav_len] = nb;
                            cav_len += 1;
                            self.bfs_queue[q_tail] = nb;
                            q_tail += 1;
                        } else {
                            nt.mark = visited_mark;
                        }
                    }
                }
            }
        }

        // Ensure cavity boundary is strictly star-shaped from `pid` (orient3d(a,b,c,p) > 0)
        // If any non-locating cavity tet has a boundary face with orient3d <= 0, drop it from cavity.
        const p = self.pts[pid];
        var changed = true;
        while (changed) {
            changed = false;
            var ci: usize = 0;
            while (ci < cav_len) {
                const tid = self.cavity[ci];
                if (tid == loc) {
                    ci += 1;
                    continue;
                }
                const t = &self.tets[tid];
                var bad = false;
                inline for (0..4) |f| {
                    const nb = t.n[f];
                    const is_boundary = (nb == NO_NEIGHBOR) or (self.tets[nb].mark != in_cav_mark);
                    if (is_boundary) {
                        const fv = FACE_VERTS[f];
                        if (pred.orient3d(self.pts[t.v[fv[0]]], self.pts[t.v[fv[1]]], self.pts[t.v[fv[2]]], p, &self.stats) <= 0.0) {
                            bad = true;
                        }
                    }
                }
                if (bad) {
                    t.mark = visited_mark;
                    cav_len -= 1;
                    self.cavity[ci] = self.cavity[cav_len];
                    changed = true;
                } else {
                    ci += 1;
                }
            }
        }

        // Collect all cavity boundary facets
        var bf_len: usize = 0;
        for (0..cav_len) |ci| {
            const tid = self.cavity[ci];
            const t = &self.tets[tid];
            inline for (0..4) |f| {
                const nb = t.n[f];
                const is_boundary = (nb == NO_NEIGHBOR) or (self.tets[nb].mark != in_cav_mark);
                if (is_boundary) {
                    const fv = FACE_VERTS[f];
                    const a = t.v[fv[0]];
                    const b = t.v[fv[1]];
                    const c = t.v[fv[2]];
                    const out_face: u8 = if (nb != NO_NEIGHBOR)
                        findFaceOpposite(&self.tets[nb], a, b, c)
                    else
                        0;
                    if (bf_len >= self.bfaces.len) return error.BoundaryOverflow;
                    self.bfaces[bf_len] = .{
                        .a = a,
                        .b = b,
                        .c = c,
                        .outside_tet = nb,
                        .outside_face = out_face,
                    };
                    bf_len += 1;
                }
            }
        }

        // Delete all old cavity tetrahedra
        for (0..cav_len) |ci| {
            self.freeTet(self.cavity[ci]);
        }

        // Create new tetrahedra (a, b, c, pid) and stitch external + internal adjacencies
        self.edge_epoch += 1;
        for (0..bf_len) |bi| {
            const bf = self.bfaces[bi];
            const ntid = try self.allocTet();
            self.new_tets[bi] = ntid;
            self.tets[ntid] = .{
                .v = .{ bf.a, bf.b, bf.c, pid },
                .n = .{ NO_NEIGHBOR, NO_NEIGHBOR, NO_NEIGHBOR, bf.outside_tet },
                .alive = true,
                .mark = 0,
            };
            if (bf.outside_tet != NO_NEIGHBOR) {
                self.tets[bf.outside_tet].n[bf.outside_face] = ntid;
            }

            // Stitch the 3 internal faces sharing boundary edges:
            // face 0 (opp a): edge (b -> c)
            // face 1 (opp b): edge (c -> a)
            // face 2 (opp c): edge (a -> b)
            self.insertEdgeAndStitch(bf.b, bf.c, ntid, 0);
            self.insertEdgeAndStitch(bf.c, bf.a, ntid, 1);
            self.insertEdgeAndStitch(bf.a, bf.b, ntid, 2);
        }

        if (bf_len > 0) {
            self.last_tet = self.new_tets[0];
        }
    }

    pub fn build(self: *Delaunay3D, alloc: std.mem.Allocator) !void {
        const order = try hilbert.computeHilbertOrder(alloc, self.pts, 4, @intCast(self.pts.len));
        for (order) |pid| {
            try self.insertPoint(pid);
        }
    }

    /// Verify 100% topological validity, positive orientation, volume conservation,
    /// and empty-circumsphere Delaunay property, plus compute SIMD-accelerated quality metrics.
    pub fn verifyAndMeasure(self: *Delaunay3D, hasher: *std.hash.XxHash64) !MeshMetrics {
        var verify_stats = pred.PredicateStats{};

        // Expected super-tetrahedron volume
        const sv0 = self.pts[0];
        const sv1 = self.pts[1];
        const sv2 = self.pts[2];
        const sv3 = self.pts[3];
        const super_vol = pred.orient3d(sv0, sv1, sv2, sv3, &verify_stats) / 6.0;

        var total_vol: f64 = 0.0;
        var hull_vol: f64 = 0.0;
        var total_alive: u32 = 0;
        var hull_tets: u32 = 0;
        var sum_re: f64 = 0.0;
        var min_dihedral: f64 = std.math.pi;

        for (0..self.tet_count) |ti| {
            const t = &self.tets[ti];
            if (!t.alive) continue;
            total_alive += 1;

            const p0 = self.pts[t.v[0]];
            const p1 = self.pts[t.v[1]];
            const p2 = self.pts[t.v[2]];
            const p3 = self.pts[t.v[3]];

            // 1. Strict positive orientation check
            const det = pred.orient3d(p0, p1, p2, p3, &verify_stats);
            if (det <= 0.0) return error.InvertedTet;
            const vol = det / 6.0;
            total_vol += vol;

            // 2. Symmetric neighbor adjacency & Delaunay empty-circumsphere check
            inline for (0..4) |f| {
                const nb = t.n[f];
                if (nb != NO_NEIGHBOR) {
                    const nt = &self.tets[nb];
                    if (!nt.alive) return error.DeadNeighbor;
                    const fv = FACE_VERTS[f];
                    const a = t.v[fv[0]];
                    const b = t.v[fv[1]];
                    const c = t.v[fv[2]];
                    const opp_f = findFaceOpposite(nt, a, b, c);
                    if (nt.n[opp_f] != @as(u32, @intCast(ti))) return error.AsymmetricNeighbor;

                    // Verify Delaunay property (only once per pair: ti < nb)
                    if (ti < nb) {
                        const opp_v = nt.v[opp_f];
                        if (pred.insphereSoS(self.pts, t.v[0], t.v[1], t.v[2], t.v[3], opp_v, &verify_stats) > 0) {
                            return error.DelaunayViolation;
                        }
                    }
                }
            }

            // 3. Convex hull interior tetrahedra (exclude super-vertices 0..3)
            const is_hull = (t.v[0] >= 4) and (t.v[1] >= 4) and (t.v[2] >= 4) and (t.v[3] >= 4);
            if (is_hull) {
                hull_tets += 1;
                hull_vol += vol;

                // SIMD-accelerated circumradius / shortest-edge ratio & dihedral angle metrics
                const q = computeTetQualitySimd(p0, p1, p2, p3, det);
                sum_re += q.radius_edge;
                if (q.min_dihedral < min_dihedral) min_dihedral = q.min_dihedral;

                // Hash canonical sorted vertex tuple of each hull tetrahedron
                var sv = t.v;
                // 4-element sorting network
                if (sv[0] > sv[1]) std.mem.swap(u32, &sv[0], &sv[1]);
                if (sv[2] > sv[3]) std.mem.swap(u32, &sv[2], &sv[3]);
                if (sv[0] > sv[2]) std.mem.swap(u32, &sv[0], &sv[2]);
                if (sv[1] > sv[3]) std.mem.swap(u32, &sv[1], &sv[3]);
                if (sv[1] > sv[2]) std.mem.swap(u32, &sv[1], &sv[2]);
                // Order-independent XOR/sum accumulator hashed below would be even better,
                // wait: tet_count iteration order is 100% deterministic because Hilbert order + pool are deterministic!
                hasher.update(std.mem.asBytes(&sv));
            }
        }

        const vol_err = @abs(total_vol - super_vol) / @max(1.0, super_vol);
        if (vol_err > 1e-6) return error.VolumeMismatch;

        return .{
            .num_points = @intCast(self.pts.len - 4),
            .total_tets_with_super = total_alive,
            .hull_tets = hull_tets,
            .super_vol_err = vol_err,
            .hull_volume = hull_vol,
            .mean_radius_edge = if (hull_tets > 0) sum_re / @as(f64, @floatFromInt(hull_tets)) else 0.0,
            .min_dihedral_rad = min_dihedral,
            .total_walk_steps = self.total_walk_steps,
            .stats = self.stats,
        };
    }
};

inline fn sub3(a: Vec3, b: Vec3) Vec3 {
    return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
}

inline fn dot3(a: Vec3, b: Vec3) f64 {
    return @mulAdd(f64, a.x, b.x, @mulAdd(f64, a.y, b.y, a.z * b.z));
}

inline fn cross3(a: Vec3, b: Vec3) Vec3 {
    return .{
        .x = @mulAdd(f64, a.y, b.z, -a.z * b.y),
        .y = @mulAdd(f64, a.z, b.x, -a.x * b.z),
        .z = @mulAdd(f64, a.x, b.y, -a.y * b.x),
    };
}

/// SIMD-accelerated tetrahedron circumradius-to-shortest-edge ratio and minimum dihedral angle.
fn computeTetQualitySimd(p0: Vec3, p1: Vec3, p2: Vec3, p3: Vec3, det: f64) struct {
    radius_edge: f64,
    min_dihedral: f64,
} {
    const a = sub3(p1, p0);
    const b = sub3(p2, p0);
    const c = sub3(p3, p0);
    const d = sub3(p2, p1);
    const e = sub3(p3, p1);
    const f = sub3(p3, p2);

    // Compute all 6 edge squared lengths using SIMD F64x4 + F64x2
    const x4 = F64x4{ a.x, b.x, c.x, d.x };
    const y4 = F64x4{ a.y, b.y, c.y, d.y };
    const z4 = F64x4{ a.z, b.z, c.z, d.z };
    const l2_4 = @mulAdd(F64x4, x4, x4, @mulAdd(F64x4, y4, y4, z4 * z4));

    const x2 = F64x2{ e.x, f.x };
    const y2 = F64x2{ e.y, f.y };
    const z2 = F64x2{ e.z, f.z };
    const l2_2 = @mulAdd(F64x2, x2, x2, @mulAdd(F64x2, y2, y2, z2 * z2));

    const min_l2 = @min(@min(@min(l2_4[0], l2_4[1]), @min(l2_4[2], l2_4[3])), @min(l2_2[0], l2_2[1]));
    const shortest_edge = @sqrt(@max(1e-18, min_l2));

    // Exact circumradius: R = || |a|^2*(b x c) + |b|^2*(c x a) + |c|^2*(a x b) || / (2 * |det|)
    const bc = cross3(b, c);
    const ca = cross3(c, a);
    const ab = cross3(a, b);
    const la2: F64x4 = @splat(l2_4[0]);
    const lb2: F64x4 = @splat(l2_4[1]);
    const lc2: F64x4 = @splat(l2_4[2]);
    const v_bc = F64x4{ bc.x, bc.y, bc.z, 0.0 };
    const v_ca = F64x4{ ca.x, ca.y, ca.z, 0.0 };
    const v_ab = F64x4{ ab.x, ab.y, ab.z, 0.0 };
    const num = @mulAdd(F64x4, la2, v_bc, @mulAdd(F64x4, lb2, v_ca, lc2 * v_ab));
    const num_norm = @sqrt(@mulAdd(f64, num[0], num[0], @mulAdd(f64, num[1], num[1], num[2] * num[2])));
    const circum_r = num_norm / (2.0 * @abs(det));

    // Compute 4 outward face unit normals to get minimum dihedral angle
    const n0 = cross3(d, e); // face (p1, p2, p3)
    const n1 = cross3(c, b); // face (p0, p3, p2)
    const n2 = cross3(a, c); // face (p0, p1, p3)
    const n3 = cross3(b, a); // face (p0, p2, p1)
    const normals = [4]Vec3{ n0, n1, n2, n3 };
    var un: [4]Vec3 = undefined;
    inline for (0..4) |i| {
        const inv_n = 1.0 / @sqrt(@max(1e-24, dot3(normals[i], normals[i])));
        un[i] = .{ .x = normals[i].x * inv_n, .y = normals[i].y * inv_n, .z = normals[i].z * inv_n };
    }

    var max_cos: f64 = -1.0;
    inline for (0..4) |i| {
        inline for (i + 1..4) |j| {
            // Dihedral angle between faces i and j is pi - acos(n_i . n_j) = acos(-n_i . n_j)
            const c_ij = dot3(un[i], un[j]);
            if (c_ij > max_cos) max_cos = c_ij;
        }
    }
    const clamped = @min(1.0, @max(-1.0, -max_cos));
    return .{
        .radius_edge = circum_r / shortest_edge,
        .min_dihedral = std.math.acos(clamped),
    };
}
