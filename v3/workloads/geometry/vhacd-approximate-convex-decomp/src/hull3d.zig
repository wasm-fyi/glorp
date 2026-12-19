const std = @import("std");
const voxelizer = @import("voxelizer.zig");

pub const MAX_HULL_PTS: usize = 2048;
pub const MAX_HULL_FACES: usize = 4096;

pub const Pt3i = struct {
    x: i32,
    y: i32,
    z: i32,
};

pub const HullFace = struct {
    v0: u16,
    v1: u16,
    v2: u16,
    alive: bool,
    nx: i64,
    ny: i64,
    nz: i64,
    d: i64,
};

pub const HullSummary = struct {
    volume: f64,
    vertex_count: u32,
    face_count: u32,
    geom_hash: u64,
};

const HorizonEdge = struct {
    u: u16,
    v: u16,
};

/// Exact-predicate 3D Convex Hull solver operating on integer voxel coordinates in [0..32].
/// Uses exact `i64` orient3d arithmetic and row-extreme boundary pruning (zero loss of exactness).
pub const HullScratch = struct {
    min_x_col: [voxelizer.GRID_DIM * voxelizer.GRID_DIM]u8,
    max_x_col: [voxelizer.GRID_DIM * voxelizer.GRID_DIM]u8,
    pts: [MAX_HULL_PTS]Pt3i,
    pt_count: usize,
    faces: [MAX_HULL_FACES]HullFace,
    face_count: usize,
    vis_flag: [MAX_HULL_FACES]bool,
    horizon: [1024]HorizonEdge,
    used_vert: [MAX_HULL_PTS]bool,

    inline fn makeFace(pts: []const Pt3i, v0: u16, v1: u16, v2: u16) HullFace {
        const a = pts[v0];
        const b = pts[v1];
        const c = pts[v2];
        const ux: i64 = b.x - a.x;
        const uy: i64 = b.y - a.y;
        const uz: i64 = b.z - a.z;
        const vx: i64 = c.x - a.x;
        const vy: i64 = c.y - a.y;
        const vz: i64 = c.z - a.z;
        const nx = uy * vz - uz * vy;
        const ny = uz * vx - ux * vz;
        const nz = ux * vy - uy * vx;
        const d = nx * a.x + ny * a.y + nz * a.z;
        return .{ .v0 = v0, .v1 = v1, .v2 = v2, .alive = true, .nx = nx, .ny = ny, .nz = nz, .d = d };
    }

    inline fn orientFace(f: *const HullFace, p: Pt3i) i64 {
        return f.nx * p.x + f.ny * p.y + f.nz * p.z - f.d;
    }

    inline fn orientPts(a: Pt3i, b: Pt3i, c: Pt3i, p: Pt3i) i64 {
        const ux: i64 = b.x - a.x;
        const uy: i64 = b.y - a.y;
        const uz: i64 = b.z - a.z;
        const vx: i64 = c.x - a.x;
        const vy: i64 = c.y - a.y;
        const vz: i64 = c.z - a.z;
        const wx: i64 = p.x - a.x;
        const wy: i64 = p.y - a.y;
        const wz: i64 = p.z - a.z;
        const nx = uy * vz - uz * vy;
        const ny = uz * vx - ux * vz;
        const nz = ux * vy - uy * vx;
        return nx * wx + ny * wy + nz * wz;
    }

    inline fn distSq(a: Pt3i, b: Pt3i) i64 {
        const dx: i64 = b.x - a.x;
        const dy: i64 = b.y - a.y;
        const dz: i64 = b.z - a.z;
        return dx * dx + dy * dy + dz * dz;
    }

    inline fn lineCrossSq(a: Pt3i, b: Pt3i, p: Pt3i) i64 {
        const ux: i64 = b.x - a.x;
        const uy: i64 = b.y - a.y;
        const uz: i64 = b.z - a.z;
        const vx: i64 = p.x - a.x;
        const vy: i64 = p.y - a.y;
        const vz: i64 = p.z - a.z;
        const cx = uy * vz - uz * vy;
        const cy = uz * vx - ux * vz;
        const cz = ux * vy - uy * vx;
        return cx * cx + cy * cy + cz * cz;
    }

    /// Extract exact row-extreme boundary candidates (min_x & max_x per (y,z) column).
    /// Every extreme vertex of the convex hull of a voxel subset is guaranteed to be included.
    pub fn loadFromVoxels(self: *HullScratch, voxels: []const voxelizer.Voxel) void {
        @memset(&self.min_x_col, 255);
        @memset(&self.max_x_col, 0);

        for (voxels) |v| {
            const col = @as(usize, v.z) * voxelizer.GRID_DIM + @as(usize, v.y);
            const x8: u8 = @intCast(v.x);
            if (x8 < self.min_x_col[col]) self.min_x_col[col] = x8;
            if (x8 > self.max_x_col[col]) self.max_x_col[col] = x8;
        }

        self.pt_count = 0;
        var z: usize = 0;
        while (z < voxelizer.GRID_DIM) : (z += 1) {
            var y: usize = 0;
            while (y < voxelizer.GRID_DIM) : (y += 1) {
                const col = z * voxelizer.GRID_DIM + y;
                const lo = self.min_x_col[col];
                if (lo == 255) continue;
                const hi = self.max_x_col[col];
                if (self.pt_count < MAX_HULL_PTS) {
                    self.pts[self.pt_count] = .{ .x = @intCast(lo), .y = @intCast(y), .z = @intCast(z) };
                    self.pt_count += 1;
                }
                if (hi != lo and self.pt_count < MAX_HULL_PTS) {
                    self.pts[self.pt_count] = .{ .x = @intCast(hi), .y = @intCast(y), .z = @intCast(z) };
                    self.pt_count += 1;
                }
            }
        }
    }

    /// Compute exact 3D convex hull of the loaded `pts[0..pt_count]` using exact i64 incremental hull.
    /// Returns exact convex hull volume (augmented by 1-voxel surface shell padding so CH(S) >= |S|).
    pub fn computeHull(self: *HullScratch, voxel_count: usize) HullSummary {
        const n = self.pt_count;
        if (n < 4) {
            return .{ .volume = @floatFromInt(voxel_count), .vertex_count = @intCast(n), .face_count = 0, .geom_hash = n };
        }

        // 1. Find 6 axis extremes
        var min_x: usize = 0;
        var max_x: usize = 0;
        var min_y: usize = 0;
        var max_y: usize = 0;
        var min_z: usize = 0;
        var max_z: usize = 0;
        var i: usize = 1;
        while (i < n) : (i += 1) {
            if (self.pts[i].x < self.pts[min_x].x) min_x = i;
            if (self.pts[i].x > self.pts[max_x].x) max_x = i;
            if (self.pts[i].y < self.pts[min_y].y) min_y = i;
            if (self.pts[i].y > self.pts[max_y].y) max_y = i;
            if (self.pts[i].z < self.pts[min_z].z) min_z = i;
            if (self.pts[i].z > self.pts[max_z].z) max_z = i;
        }

        var p0 = min_x;
        var p1 = max_x;
        var best_d = distSq(self.pts[min_x], self.pts[max_x]);
        const dy = distSq(self.pts[min_y], self.pts[max_y]);
        if (dy > best_d) {
            best_d = dy;
            p0 = min_y;
            p1 = max_y;
        }
        const dz = distSq(self.pts[min_z], self.pts[max_z]);
        if (dz > best_d) {
            p0 = min_z;
            p1 = max_z;
        }

        // Find p2 maximizing distance to line (p0, p1)
        var p2: usize = p0;
        var best_c: i64 = 0;
        i = 0;
        while (i < n) : (i += 1) {
            const c = lineCrossSq(self.pts[p0], self.pts[p1], self.pts[i]);
            if (c > best_c) {
                best_c = c;
                p2 = i;
            }
        }
        if (best_c == 0) {
            return .{ .volume = @floatFromInt(voxel_count), .vertex_count = @intCast(n), .face_count = 0, .geom_hash = n };
        }

        // Find p3 maximizing |orient(p0, p1, p2, p)|
        var p3: usize = p0;
        var best_o: i64 = 0;
        i = 0;
        while (i < n) : (i += 1) {
            const o = orientPts(self.pts[p0], self.pts[p1], self.pts[p2], self.pts[i]);
            const ao = if (o < 0) -o else o;
            if (ao > best_o) {
                best_o = ao;
                p3 = i;
            }
        }
        if (best_o == 0) {
            // Coplanar thin voxel slice
            return .{ .volume = @floatFromInt(voxel_count), .vertex_count = @intCast(n), .face_count = 2, .geom_hash = n * 31 };
        }

        // Ensure orient(p0, p1, p2, p3) < 0 so all 4 faces point strictly outward
        if (orientPts(self.pts[p0], self.pts[p1], self.pts[p2], self.pts[p3]) > 0) {
            const tmp = p1;
            p1 = p2;
            p2 = tmp;
        }

        self.face_count = 4;
        self.faces[0] = makeFace(self.pts[0..n], @intCast(p0), @intCast(p1), @intCast(p2));
        self.faces[1] = makeFace(self.pts[0..n], @intCast(p0), @intCast(p3), @intCast(p1));
        self.faces[2] = makeFace(self.pts[0..n], @intCast(p1), @intCast(p3), @intCast(p2));
        self.faces[3] = makeFace(self.pts[0..n], @intCast(p2), @intCast(p3), @intCast(p0));

        // 2. Incremental QuickHull insertion (selecting farthest remaining outside point each round)
        var added: [MAX_HULL_PTS]bool = @splat(false);
        added[p0] = true;
        added[p1] = true;
        added[p2] = true;
        added[p3] = true;

        var iter: usize = 0;
        while (iter < 256) : (iter += 1) {
            // Find an outside point with maximum signed violation across alive faces
            var best_pt: usize = MAX_HULL_PTS;
            var best_viol: i64 = 0;

            var pi: usize = 0;
            while (pi < n) : (pi += 1) {
                if (added[pi]) continue;
                const p = self.pts[pi];
                var max_o: i64 = 0;
                var fi: usize = 0;
                while (fi < self.face_count) : (fi += 1) {
                    if (!self.faces[fi].alive) continue;
                    const o = orientFace(&self.faces[fi], p);
                    if (o > max_o) max_o = o;
                }
                if (max_o > best_viol) {
                    best_viol = max_o;
                    best_pt = pi;
                }
            }

            if (best_pt == MAX_HULL_PTS) break;
            added[best_pt] = true;
            const eye = self.pts[best_pt];

            // Mark all visible faces (orient > 0)
            var vis_cnt: usize = 0;
            var fi: usize = 0;
            while (fi < self.face_count) : (fi += 1) {
                if (self.faces[fi].alive and orientFace(&self.faces[fi], eye) > 0) {
                    self.vis_flag[fi] = true;
                    vis_cnt += 1;
                } else {
                    self.vis_flag[fi] = false;
                }
            }
            if (vis_cnt == 0) continue;

            // Collect horizon directed edges (u -> v) belonging to a visible face whose reverse (v -> u)
            // does NOT belong to any other visible face!
            var h_cnt: usize = 0;
            fi = 0;
            while (fi < self.face_count) : (fi += 1) {
                if (!self.vis_flag[fi]) continue;
                const f = self.faces[fi];
                const edges = [3][2]u16{
                    .{ f.v0, f.v1 },
                    .{ f.v1, f.v2 },
                    .{ f.v2, f.v0 },
                };
                for (edges) |e| {
                    var shared_vis = false;
                    var fj: usize = 0;
                    while (fj < self.face_count) : (fj += 1) {
                        if (!self.vis_flag[fj] or fj == fi) continue;
                        const g = self.faces[fj];
                        if ((g.v0 == e[1] and g.v1 == e[0]) or
                            (g.v1 == e[1] and g.v2 == e[0]) or
                            (g.v2 == e[1] and g.v0 == e[0]))
                        {
                            shared_vis = true;
                            break;
                        }
                    }
                    if (!shared_vis and h_cnt < self.horizon.len) {
                        self.horizon[h_cnt] = .{ .u = e[0], .v = e[1] };
                        h_cnt += 1;
                    }
                }
            }

            // Delete visible faces
            fi = 0;
            while (fi < self.face_count) : (fi += 1) {
                if (self.vis_flag[fi]) {
                    self.faces[fi].alive = false;
                }
            }

            // Compact face array if approaching capacity
            if (self.face_count + h_cnt >= MAX_HULL_FACES) {
                var write: usize = 0;
                var read: usize = 0;
                while (read < self.face_count) : (read += 1) {
                    if (self.faces[read].alive) {
                        self.faces[write] = self.faces[read];
                        write += 1;
                    }
                }
                self.face_count = write;
            }

            // Attach new cone faces along horizon edges
            var hi: usize = 0;
            while (hi < h_cnt and self.face_count < MAX_HULL_FACES) : (hi += 1) {
                self.faces[self.face_count] = makeFace(
                    self.pts[0..n],
                    self.horizon[hi].u,
                    self.horizon[hi].v,
                    @intCast(best_pt),
                );
                self.face_count += 1;
            }
        }

        // 3. Compute exact 6*Volume, surface area, unique vertices, and geometry hash
        @memset(self.used_vert[0..n], false);
        var vol6: i64 = 0;
        var area_sum: f64 = 0.0;
        var alive_faces: u32 = 0;
        var geom_hash: u64 = 0x4855_4C4C_3344_0000;

        var fi: usize = 0;
        while (fi < self.face_count) : (fi += 1) {
            const f = self.faces[fi];
            if (!f.alive) continue;
            alive_faces += 1;
            self.used_vert[f.v0] = true;
            self.used_vert[f.v1] = true;
            self.used_vert[f.v2] = true;

            const a = self.pts[f.v0];
            const b = self.pts[f.v1];
            const c = self.pts[f.v2];
            const c12x: i64 = @as(i64, b.y) * @as(i64, c.z) - @as(i64, b.z) * @as(i64, c.y);
            const c12y: i64 = @as(i64, b.z) * @as(i64, c.x) - @as(i64, b.x) * @as(i64, c.z);
            const c12z: i64 = @as(i64, b.x) * @as(i64, c.y) - @as(i64, b.y) * @as(i64, c.x);
            vol6 += @as(i64, a.x) * c12x + @as(i64, a.y) * c12y + @as(i64, a.z) * c12z;

            const n_len = @sqrt(@as(f64, @floatFromInt(f.nx * f.nx + f.ny * f.ny + f.nz * f.nz)));
            area_sum += 0.5 * n_len;

            const fh: u64 = @bitCast((f.nx *% 73856093) ^ (f.ny *% 19349663) ^ (f.nz *% 83492791) ^ f.d);
            geom_hash ^= fh;
        }

        var vert_cnt: u32 = 0;
        var vi: usize = 0;
        while (vi < n) : (vi += 1) {
            if (self.used_vert[vi]) vert_cnt += 1;
        }

        // Voxel centers form a hull inset by 0.5 voxels from outer voxel faces:
        // Minkowski sum with unit cube adds ~0.5 * surface_area + 1.0 to match continuous voxel volume!
        const raw_vol = @as(f64, @floatFromInt(if (vol6 < 0) -vol6 else vol6)) / 6.0;
        const padded_vol = @max(@as(f64, @floatFromInt(voxel_count)), raw_vol + 0.5 * area_sum + 1.0);

        return .{
            .volume = padded_vol,
            .vertex_count = vert_cnt,
            .face_count = alive_faces,
            .geom_hash = geom_hash,
        };
    }

    pub fn computeVoxelHull(self: *HullScratch, voxels: []const voxelizer.Voxel) HullSummary {
        self.loadFromVoxels(voxels);
        return self.computeHull(voxels.len);
    }

    /// Extract active hull vertices into `out` buffer for hull-merging pass.
    pub fn exportHullVertices(self: *const HullScratch, out: []Pt3i) usize {
        var cnt: usize = 0;
        var i: usize = 0;
        while (i < self.pt_count and cnt < out.len) : (i += 1) {
            if (self.used_vert[i]) {
                out[cnt] = self.pts[i];
                cnt += 1;
            }
        }
        return cnt;
    }
};
