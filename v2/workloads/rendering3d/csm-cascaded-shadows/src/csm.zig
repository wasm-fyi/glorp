const std = @import("std");
const m = @import("math3d.zig");
const sc = @import("scene.zig");

const Vec3 = m.Vec3;
const F32x4 = m.F32x4;

pub const NUM_CASCADES: usize = 4;
pub const SHADOW_RES: usize = 96;
pub const VIEW_W: usize = 128;
pub const VIEW_H: usize = 72;

pub const Cascade = struct {
    split_near: f32,
    split_far: f32,
    light_origin: Vec3,
    min_x: f32,
    max_x: f32,
    min_y: f32,
    max_y: f32,
    min_z: f32,
    max_z: f32,
    texel_world_size: f32,
    depth: [SHADOW_RES * SHADOW_RES]f32,
};

pub const CsmSystem = struct {
    light_dir: Vec3, // direction FROM surface TO sun
    light_right: Vec3,
    light_up: Vec3,
    light_fwd: Vec3, // direction sun rays travel (-light_dir)
    cascades: [NUM_CASCADES]Cascade,
    splits: [NUM_CASCADES + 1]f32,

    pub fn init(cam: m.Camera, sun_dir_to_light: Vec3, lambda: f32) CsmSystem {
        const l_to = sun_dir_to_light.norm();
        const l_fwd = l_to.mul(-1.0);
        const l_right = Vec3.cross(l_fwd, Vec3.new(0.0, 1.0, 0.0)).norm();
        const l_up = Vec3.cross(l_right, l_fwd);

        var sys: CsmSystem = undefined;
        sys.light_dir = l_to;
        sys.light_fwd = l_fwd;
        sys.light_right = l_right;
        sys.light_up = l_up;

        sys.splits[0] = cam.near_z;
        const ratio = cam.far_z / cam.near_z;
        for (1..NUM_CASCADES) |i| {
            const p = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(NUM_CASCADES));
            const d_log = cam.near_z * std.math.pow(f32, ratio, p);
            const d_lin = cam.near_z + (cam.far_z - cam.near_z) * p;
            sys.splits[i] = d_lin * (1.0 - lambda) + d_log * lambda;
        }
        sys.splits[NUM_CASCADES] = cam.far_z;

        const ndc_corners = [4][2]f32{
            .{ -1.0, -1.0 },
            .{ 1.0, -1.0 },
            .{ -1.0, 1.0 },
            .{ 1.0, 1.0 },
        };

        for (0..NUM_CASCADES) |c| {
            const zn = sys.splits[c];
            const zf = sys.splits[c + 1];

            var corners: [8]Vec3 = undefined;
            var center = Vec3.new(0.0, 0.0, 0.0);
            for (0..4) |k| {
                corners[k] = cam.frustumCornerWorld(ndc_corners[k][0], ndc_corners[k][1], zn);
                corners[k + 4] = cam.frustumCornerWorld(ndc_corners[k][0], ndc_corners[k][1], zf);
                center = center.add(corners[k]).add(corners[k + 4]);
            }
            center = center.mul(1.0 / 8.0);

            var radius: f32 = 0.0;
            for (corners) |p| {
                const d = Vec3.sub(p, center);
                radius = @max(radius, @sqrt(Vec3.dot(d, d)));
            }
            // Quantize radius slightly to avoid sub-texel breathing
            radius = @ceil(radius * 16.0) / 16.0;

            const texel_size = (2.0 * radius) / @as(f32, @floatFromInt(SHADOW_RES));
            const cx_l = Vec3.dot(center, l_right);
            const cy_l = Vec3.dot(center, l_up);
            const cz_l = Vec3.dot(center, l_fwd);

            // World-texel snapping in light space
            const snapped_cx = @floor(cx_l / texel_size) * texel_size;
            const snapped_cy = @floor(cy_l / texel_size) * texel_size;

            sys.cascades[c].split_near = zn;
            sys.cascades[c].split_far = zf;
            sys.cascades[c].light_origin = Vec3.new(0.0, 0.0, 0.0);
            sys.cascades[c].min_x = snapped_cx - radius;
            sys.cascades[c].max_x = snapped_cx + radius;
            sys.cascades[c].min_y = snapped_cy - radius;
            sys.cascades[c].max_y = snapped_cy + radius;
            sys.cascades[c].min_z = cz_l - radius - 45.0;
            sys.cascades[c].max_z = cz_l + radius + 35.0;
            sys.cascades[c].texel_world_size = texel_size;
            @memset(&sys.cascades[c].depth, 1.0);
        }

        return sys;
    }

    pub fn rasterizeScene(self: *CsmSystem, tris: []const sc.Triangle) void {
        for (0..NUM_CASCADES) |c| {
            rasterizeCascade(&self.cascades[c], self.light_right, self.light_up, self.light_fwd, tris);
        }
    }

    pub fn sampleShadow(self: *const CsmSystem, world_pos: Vec3, normal: Vec3, view_z: f32, px: usize, py: usize, out_cascade: *usize) f32 {
        var c_idx: usize = NUM_CASCADES - 1;
        for (0..NUM_CASCADES) |c| {
            if (view_z <= self.cascades[c].split_far) {
                c_idx = c;
                break;
            }
        }
        out_cascade.* = c_idx;

        const vis0 = self.sampleCascadePcf(&self.cascades[c_idx], world_pos, normal, px, py);

        // Smooth inter-cascade transition across the outer 18% of split_far
        if (c_idx + 1 < NUM_CASCADES) {
            const c_near = self.cascades[c_idx].split_near;
            const c_far = self.cascades[c_idx].split_far;
            const blend_start = c_near + (c_far - c_near) * 0.82;
            if (view_z > blend_start) {
                const alpha = m.clampf((view_z - blend_start) / @max(1e-4, c_far - blend_start), 0.0, 1.0);
                const vis1 = self.sampleCascadePcf(&self.cascades[c_idx + 1], world_pos, normal, px, py);
                return vis0 * (1.0 - alpha) + vis1 * alpha;
            }
        }
        return vis0;
    }

    fn sampleCascadePcf(self: *const CsmSystem, cas: *const Cascade, world_pos: Vec3, normal: Vec3, px: usize, py: usize) f32 {
        const ndotl = m.clampf(Vec3.dot(normal, self.light_dir), 0.0, 1.0);
        const normal_bias = cas.texel_world_size * (1.2 + 1.8 * (1.0 - ndotl));
        const biased_pos = world_pos.add(normal.mul(normal_bias));

        const lx = Vec3.dot(biased_pos, self.light_right);
        const ly = Vec3.dot(biased_pos, self.light_up);
        const lz = Vec3.dot(biased_pos, self.light_fwd);

        const u = (lx - cas.min_x) / (cas.max_x - cas.min_x);
        const v = (ly - cas.min_y) / (cas.max_y - cas.min_y);
        const z = (lz - cas.min_z) / (cas.max_z - cas.min_z) - 0.0025;

        if (u < 0.0 or u > 1.0 or v < 0.0 or v > 1.0 or z <= 0.0 or z >= 1.0) {
            return 1.0;
        }

        // Interleaved gradient noise rotation angle for PCF Vogel disk
        const fx = @as(f32, @floatFromInt(px));
        const fy = @as(f32, @floatFromInt(py));
        const ign = @mod(52.9829189 * @mod(0.06711056 * fx + 0.00583715 * fy, 1.0), 1.0);
        const theta = ign * 2.0 * std.math.pi;
        const cs = @cos(theta);
        const sn = @sin(theta);

        // 8-tap Vogel disk offsets processed in two 4-lane SIMD batches
        const ox0 = F32x4{ 0.250, -0.453, 0.214, 0.340 };
        const oy0 = F32x4{ 0.000, 0.335, -0.605, 0.674 };
        const ox1 = F32x4{ -0.785, 0.669, -0.025, -0.680 };
        const oy1 = F32x4{ -0.180, -0.576, 0.946, -0.690 };

        const filter_r = 1.65 / @as(f32, @floatFromInt(SHADOW_RES));
        const lit0 = pcfBatch4(&cas.depth, u, v, z, ox0, oy0, cs, sn, filter_r);
        const lit1 = pcfBatch4(&cas.depth, u, v, z, ox1, oy1, cs, sn, filter_r);
        return (lit0 + lit1) * 0.125;
    }
};

fn pcfBatch4(
    depth: *const [SHADOW_RES * SHADOW_RES]f32,
    u: f32,
    v: f32,
    z: f32,
    ox: F32x4,
    oy: F32x4,
    cs: f32,
    sn: f32,
    radius: f32,
) f32 {
    const vcs: F32x4 = @splat(cs * radius);
    const vsn: F32x4 = @splat(sn * radius);
    const ru = @as(F32x4, @splat(u)) + (ox * vcs - oy * vsn);
    const rv = @as(F32x4, @splat(v)) + (ox * vsn + oy * vcs);

    const res_f: F32x4 = @splat(@as(f32, @floatFromInt(SHADOW_RES)));
    const max_i: @Vector(4, i32) = @splat(@as(i32, SHADOW_RES - 1));
    const zero_i: @Vector(4, i32) = @splat(0);

    const ix = @max(zero_i, @min(max_i, @as(@Vector(4, i32), @intFromFloat(ru * res_f))));
    const iy = @max(zero_i, @min(max_i, @as(@Vector(4, i32), @intFromFloat(rv * res_f))));

    var d_samples: F32x4 = undefined;
    inline for (0..4) |lane| {
        const idx = @as(usize, @intCast(iy[lane])) * SHADOW_RES + @as(usize, @intCast(ix[lane]));
        d_samples[lane] = depth[idx];
    }

    const vz: F32x4 = @splat(z);
    const pass_mask = vz <= d_samples;
    const ones: F32x4 = @splat(1.0);
    const zeros: F32x4 = @splat(0.0);
    const vis_vec = @select(f32, pass_mask, ones, zeros);
    return @reduce(.Add, vis_vec);
}

fn rasterizeCascade(cas: *Cascade, lr: Vec3, lu: Vec3, lf: Vec3, tris: []const sc.Triangle) void {
    const inv_x = @as(f32, @floatFromInt(SHADOW_RES)) / (cas.max_x - cas.min_x);
    const inv_y = @as(f32, @floatFromInt(SHADOW_RES)) / (cas.max_y - cas.min_y);
    const inv_z = 1.0 / (cas.max_z - cas.min_z);

    for (tris) |tri| {
        const p0 = Vec3.new((Vec3.dot(tri.v0, lr) - cas.min_x) * inv_x, (Vec3.dot(tri.v0, lu) - cas.min_y) * inv_y, (Vec3.dot(tri.v0, lf) - cas.min_z) * inv_z);
        const p1 = Vec3.new((Vec3.dot(tri.v1, lr) - cas.min_x) * inv_x, (Vec3.dot(tri.v1, lu) - cas.min_y) * inv_y, (Vec3.dot(tri.v1, lf) - cas.min_z) * inv_z);
        const p2 = Vec3.new((Vec3.dot(tri.v2, lr) - cas.min_x) * inv_x, (Vec3.dot(tri.v2, lu) - cas.min_y) * inv_y, (Vec3.dot(tri.v2, lf) - cas.min_z) * inv_z);

        const area = (p1.x - p0.x) * (p2.y - p0.y) - (p1.y - p0.y) * (p2.x - p0.x);
        if (@abs(area) < 1e-5) continue;
        const inv_area = 1.0 / area;

        const min_fx = @min(p0.x, @min(p1.x, p2.x));
        const max_fx = @max(p0.x, @max(p1.x, p2.x));
        const min_fy = @min(p0.y, @min(p1.y, p2.y));
        const max_fy = @max(p0.y, @max(p1.y, p2.y));

        if (max_fx < 0.0 or min_fx >= @as(f32, @floatFromInt(SHADOW_RES)) or max_fy < 0.0 or min_fy >= @as(f32, @floatFromInt(SHADOW_RES))) {
            continue;
        }

        const x0: usize = @intFromFloat(@max(0.0, @floor(min_fx)));
        const x1: usize = @min(SHADOW_RES - 1, @as(usize, @intFromFloat(@max(0.0, @ceil(max_fx)))));
        const y0: usize = @intFromFloat(@max(0.0, @floor(min_fy)));
        const y1: usize = @min(SHADOW_RES - 1, @as(usize, @intFromFloat(@max(0.0, @ceil(max_fy)))));

        const sign: f32 = if (area > 0.0) 1.0 else -1.0;

        for (y0..y1 + 1) |py| {
            const fy = @as(f32, @floatFromInt(py)) + 0.5;
            var px: usize = x0;
            // Process 4 horizontal pixels simultaneously via SIMD128
            while (px + 3 <= x1) : (px += 4) {
                const fx4 = F32x4{
                    @as(f32, @floatFromInt(px)) + 0.5,
                    @as(f32, @floatFromInt(px + 1)) + 0.5,
                    @as(f32, @floatFromInt(px + 2)) + 0.5,
                    @as(f32, @floatFromInt(px + 3)) + 0.5,
                };
                const fy4: F32x4 = @splat(fy);

                const e0 = (@as(F32x4, @splat(p2.x - p1.x)) * (fy4 - @as(F32x4, @splat(p1.y))) - @as(F32x4, @splat(p2.y - p1.y)) * (fx4 - @as(F32x4, @splat(p1.x)))) * @as(F32x4, @splat(sign));
                const e1 = (@as(F32x4, @splat(p0.x - p2.x)) * (fy4 - @as(F32x4, @splat(p2.y))) - @as(F32x4, @splat(p0.y - p2.y)) * (fx4 - @as(F32x4, @splat(p2.x)))) * @as(F32x4, @splat(sign));
                const e2 = (@as(F32x4, @splat(p1.x - p0.x)) * (fy4 - @as(F32x4, @splat(p0.y))) - @as(F32x4, @splat(p1.y - p0.y)) * (fx4 - @as(F32x4, @splat(p0.x)))) * @as(F32x4, @splat(sign));

                const zero4: F32x4 = @splat(-1e-5);
                const inside = (e0 >= zero4) & (e1 >= zero4) & (e2 >= zero4);
                const inv_a_abs: F32x4 = @splat(@abs(inv_area));
                const w0 = e0 * inv_a_abs;
                const w1 = e1 * inv_a_abs;
                const w2 = e2 * inv_a_abs;
                const z4 = w0 * @as(F32x4, @splat(p0.z)) + w1 * @as(F32x4, @splat(p1.z)) + w2 * @as(F32x4, @splat(p2.z));

                const row_off = py * SHADOW_RES + px;
                const old_z = F32x4{
                    cas.depth[row_off + 0],
                    cas.depth[row_off + 1],
                    cas.depth[row_off + 2],
                    cas.depth[row_off + 3],
                };
                const z_valid = inside & (z4 >= @as(F32x4, @splat(0.0))) & (z4 < old_z);
                const new_z = @select(f32, z_valid, z4, old_z);
                inline for (0..4) |lane| {
                    cas.depth[row_off + lane] = new_z[lane];
                }
            }
            while (px <= x1) : (px += 1) {
                const fx = @as(f32, @floatFromInt(px)) + 0.5;
                const e0 = ((p2.x - p1.x) * (fy - p1.y) - (p2.y - p1.y) * (fx - p1.x)) * sign;
                const e1 = ((p0.x - p2.x) * (fy - p2.y) - (p0.y - p2.y) * (fx - p2.x)) * sign;
                const e2 = ((p1.x - p0.x) * (fy - p0.y) - (p1.y - p0.y) * (fx - p0.x)) * sign;
                if (e0 >= -1e-5 and e1 >= -1e-5 and e2 >= -1e-5) {
                    const inv_a = @abs(inv_area);
                    const z = (e0 * p0.z + e1 * p1.z + e2 * p2.z) * inv_a;
                    const idx = py * SHADOW_RES + px;
                    if (z >= 0.0 and z < cas.depth[idx]) {
                        cas.depth[idx] = z;
                    }
                }
            }
        }
    }
}
