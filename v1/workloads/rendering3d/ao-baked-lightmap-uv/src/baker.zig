const std = @import("std");
const m = @import("mesh.zig");
const bvh_mod = @import("bvh.zig");
const Vec3 = m.Vec3;

pub const LM_RES: usize = 64;
pub const LM_TEXELS: usize = LM_RES * LM_RES;
pub const RAYS_PER_TEXEL: usize = 64;
pub const AO_RADIUS: f32 = 2.6;

pub const Lightmap = struct {
    world_pos: [LM_TEXELS]Vec3,
    world_norm: [LM_TEXELS]Vec3,
    valid: [LM_TEXELS]u8,
    ao_raw: [LM_TEXELS]f32,
    ao_filtered: [LM_TEXELS]f32,
    valid_count: u64,
    total_rays: u64,
    total_hits: u64,

    pub fn clear(self: *Lightmap) void {
        for (0..LM_TEXELS) |i| {
            self.world_pos[i] = .{ .x = 0, .y = 0, .z = 0 };
            self.world_norm[i] = .{ .x = 0, .y = 1, .z = 0 };
            self.valid[i] = 0;
            self.ao_raw[i] = 1.0;
            self.ao_filtered[i] = 1.0;
        }
        self.valid_count = 0;
        self.total_rays = 0;
        self.total_hits = 0;
    }

    inline fn edge2d(ax: f32, ay: f32, bx: f32, by: f32, px: f32, py: f32) f32 {
        return (bx - ax) * (py - ay) - (by - ay) * (px - ax);
    }

    pub fn rasterizeUVCharts(self: *Lightmap, mesh: *const m.SceneMesh) void {
        const res_f: f32 = @floatFromInt(LM_RES);
        for (0..mesh.count) |ti| {
            const tri = &mesh.tris[ti];
            const ax = tri.v0.u * res_f;
            const ay = tri.v0.v * res_f;
            var bx = tri.v1.u * res_f;
            var by = tri.v1.v * res_f;
            var cx = tri.v2.u * res_f;
            var cy = tri.v2.v * res_f;

            var va = tri.v0;
            var vb = tri.v1;
            var vc = tri.v2;

            var area = edge2d(ax, ay, bx, by, cx, cy);
            if (@abs(area) < 1e-6) continue;
            if (area < 0.0) {
                area = -area;
                const tx = bx;
                const ty = by;
                bx = cx;
                by = cy;
                cx = tx;
                cy = ty;
                const tv = vb;
                vb = vc;
                vc = tv;
            }
            const inv_area = 1.0 / area;

            const x0: usize = @intFromFloat(@max(0.0, @floor(@min(ax, @min(bx, cx)))));
            const x1: usize = @intFromFloat(@min(res_f - 1.0, @ceil(@max(ax, @max(bx, cx)))));
            const y0: usize = @intFromFloat(@max(0.0, @floor(@min(ay, @min(by, cy)))));
            const y1: usize = @intFromFloat(@min(res_f - 1.0, @ceil(@max(ay, @max(by, cy)))));

            var py = y0;
            while (py <= y1) : (py += 1) {
                const cy_p: f32 = @as(f32, @floatFromInt(py)) + 0.5;
                var px = x0;
                while (px <= x1) : (px += 1) {
                    const cx_p: f32 = @as(f32, @floatFromInt(px)) + 0.5;
                    const e0 = edge2d(bx, by, cx, cy, cx_p, cy_p);
                    const e1 = edge2d(cx, cy, ax, ay, cx_p, cy_p);
                    const e2 = edge2d(ax, ay, bx, by, cx_p, cy_p);
                    if (e0 < -1e-4 or e1 < -1e-4 or e2 < -1e-4) continue;

                    const l0 = e0 * inv_area;
                    const l1 = e1 * inv_area;
                    const l2 = e2 * inv_area;

                    const idx = py * LM_RES + px;
                    if (self.valid[idx] == 0) {
                        self.valid[idx] = 1;
                        self.valid_count += 1;
                    }
                    self.world_pos[idx] = Vec3.add(
                        Vec3.add(va.pos.scale(l0), vb.pos.scale(l1)),
                        vc.pos.scale(l2),
                    );
                    self.world_norm[idx] = Vec3.add(
                        Vec3.add(va.normal.scale(l0), vb.normal.scale(l1)),
                        vc.normal.scale(l2),
                    ).normalize();
                }
            }
        }
    }

    inline fn radicalInverseBase2(bits_in: u32) f32 {
        var bits = (bits_in << 16) | (bits_in >> 16);
        bits = ((bits & 0x55555555) << 1) | ((bits & 0xAAAAAAAA) >> 1);
        bits = ((bits & 0x33333333) << 2) | ((bits & 0xCCCCCCCC) >> 2);
        bits = ((bits & 0x0F0F0F0F) << 4) | ((bits & 0xF0F0F0F0) >> 4);
        bits = ((bits & 0x00FF00FF) << 8) | ((bits & 0xFF00FF00) >> 8);
        return @as(f32, @floatFromInt(bits)) * 2.3283064365386963e-10;
    }

    inline fn buildBasis(n: Vec3) struct { t: Vec3, b: Vec3 } {
        // Duff et al. 2017 branchless orthonormal basis
        const sign: f32 = if (n.z >= 0.0) 1.0 else -1.0;
        const a = -1.0 / (sign + n.z);
        const bb = n.x * n.y * a;
        return .{
            .t = .{ .x = 1.0 + sign * n.x * n.x * a, .y = sign * bb, .z = -sign * n.x },
            .b = .{ .x = bb, .y = sign + n.y * n.y * a, .z = -n.y },
        };
    }

    pub fn bakeAO(self: *Lightmap, mesh: *const m.SceneMesh, bvh: *const bvh_mod.BVH) void {
        for (0..LM_TEXELS) |idx| {
            if (self.valid[idx] == 0) continue;

            const n = self.world_norm[idx];
            const ro = Vec3.add(self.world_pos[idx], n.scale(1.5e-3));
            const basis = buildBasis(n);

            // Per-texel Cranley-Patterson rotation hash
            var h: u32 = @truncate(idx *% 0x9e3779b1);
            h ^= h >> 16;
            h *%= 0x85ebca6b;
            h ^= h >> 13;
            const rot_u = @as(f32, @floatFromInt(h & 0xffff)) / 65536.0;
            const rot_v = @as(f32, @floatFromInt(h >> 16)) / 65536.0;

            var hits: u32 = 0;
            for (0..RAYS_PER_TEXEL) |r| {
                var r_u1 = (@as(f32, @floatFromInt(r)) + 0.5) / @as(f32, @floatFromInt(RAYS_PER_TEXEL)) + rot_u;
                r_u1 -= @floor(r_u1);
                var r_u2 = radicalInverseBase2(@intCast(r)) + rot_v;
                r_u2 -= @floor(r_u2);

                // Cosine-weighted hemisphere sampling
                const r_disk = @sqrt(r_u1);
                const phi = r_u2 * std.math.tau;
                const lx = r_disk * @cos(phi);
                const ly = r_disk * @sin(phi);
                const lz = @sqrt(@max(0.0, 1.0 - r_u1));

                const dir = Vec3.add(
                    Vec3.add(basis.t.scale(lx), basis.b.scale(ly)),
                    n.scale(lz),
                ).normalize();

                self.total_rays += 1;
                if (bvh.anyHit(mesh, ro, dir, 1e-3, AO_RADIUS)) {
                    hits += 1;
                    self.total_hits += 1;
                }
            }

            self.ao_raw[idx] = 1.0 - (@as(f32, @floatFromInt(hits)) / @as(f32, @floatFromInt(RAYS_PER_TEXEL)));
        }
    }

    pub fn smoothAndDilate(self: *Lightmap) void {
        // 3x3 normal-aware smoothing on valid texels + 1-texel seam dilation into invalid neighbors
        for (0..LM_RES) |y| {
            for (0..LM_RES) |x| {
                const idx = y * LM_RES + x;
                const is_valid = self.valid[idx] != 0;
                const center_n = self.world_norm[idx];

                var sum: f32 = 0.0;
                var w_sum: f32 = 0.0;

                var dy: isize = -1;
                while (dy <= 1) : (dy += 1) {
                    const ny_i = @as(isize, @intCast(y)) + dy;
                    if (ny_i < 0 or ny_i >= @as(isize, @intCast(LM_RES))) continue;
                    var dx: isize = -1;
                    while (dx <= 1) : (dx += 1) {
                        const nx_i = @as(isize, @intCast(x)) + dx;
                        if (nx_i < 0 or nx_i >= @as(isize, @intCast(LM_RES))) continue;
                        const nidx = @as(usize, @intCast(ny_i)) * LM_RES + @as(usize, @intCast(nx_i));
                        if (self.valid[nidx] == 0) continue;

                        if (is_valid) {
                            const ndot = Vec3.dot(center_n, self.world_norm[nidx]);
                            if (ndot < 0.7) continue;
                            const w: f32 = if (dx == 0 and dy == 0) 2.0 else 1.0;
                            sum += self.ao_raw[nidx] * w;
                            w_sum += w;
                        } else {
                            sum += self.ao_raw[nidx];
                            w_sum += 1.0;
                        }
                    }
                }

                self.ao_filtered[idx] = if (w_sum > 0.0) sum / w_sum else 0.0;
            }
        }
    }
};
