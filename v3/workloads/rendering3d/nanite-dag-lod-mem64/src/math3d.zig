const std = @import("std");

pub const F32x4 = @Vector(4, f32);
pub const I32x4 = @Vector(4, i32);

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn init(x: f32, y: f32, z: f32) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn zero() Vec3 {
        return .{ .x = 0.0, .y = 0.0, .z = 0.0 };
    }

    pub inline fn add(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x + o.x, .y = self.y + o.y, .z = self.z + o.z };
    }

    pub inline fn sub(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x - o.x, .y = self.y - o.y, .z = self.z - o.z };
    }

    pub inline fn scale(self: Vec3, s: f32) Vec3 {
        return .{ .x = self.x * s, .y = self.y * s, .z = self.z * s };
    }

    pub inline fn mul(self: Vec3, o: Vec3) Vec3 {
        return .{ .x = self.x * o.x, .y = self.y * o.y, .z = self.z * o.z };
    }

    pub inline fn dot(self: Vec3, o: Vec3) f32 {
        return self.x * o.x + self.y * o.y + self.z * o.z;
    }

    pub inline fn cross(self: Vec3, o: Vec3) Vec3 {
        return .{
            .x = self.y * o.z - self.z * o.y,
            .y = self.z * o.x - self.x * o.z,
            .z = self.x * o.y - self.y * o.x,
        };
    }

    pub inline fn lenSq(self: Vec3) f32 {
        return self.dot(self);
    }

    pub inline fn len(self: Vec3) f32 {
        return @sqrt(self.dot(self));
    }

    pub inline fn normalize(self: Vec3) Vec3 {
        const l = self.len();
        if (l > 1e-10) {
            return self.scale(1.0 / l);
        }
        return .{ .x = 0.0, .y = 1.0, .z = 0.0 };
    }

    pub inline fn min(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = @min(a.x, b.x),
            .y = @min(a.y, b.y),
            .z = @min(a.z, b.z),
        };
    }

    pub inline fn max(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = @max(a.x, b.x),
            .y = @max(a.y, b.y),
            .z = @max(a.z, b.z),
        };
    }
};

pub const Vec4 = struct {
    x: f32,
    y: f32,
    z: f32,
    w: f32,
};

pub const BoundingSphere = struct {
    center: Vec3,
    radius: f32,

    pub fn merge(a: BoundingSphere, b: BoundingSphere) BoundingSphere {
        const diff = b.center.sub(a.center);
        const d = diff.len();
        if (d + b.radius <= a.radius) return a;
        if (d + a.radius <= b.radius) return b;
        const new_r = 0.5 * (d + a.radius + b.radius);
        const shift = if (d > 1e-8) (new_r - a.radius) / d else 0.0;
        return .{
            .center = a.center.add(diff.scale(shift)),
            .radius = new_r,
        };
    }
};

pub const NormalCone = struct {
    axis: Vec3,
    cutoff: f32, // if dot(view_dir, axis) > cutoff => entire cluster is backfacing
};

pub const Mat4 = struct {
    // Row-major 4x4 matrix
    m: [16]f32,

    pub fn identity() Mat4 {
        return .{ .m = .{
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        } };
    }

    pub fn translateScale(tx: f32, ty: f32, tz: f32, sx: f32, sy: f32, sz: f32) Mat4 {
        return .{ .m = .{
            sx, 0,  0,  tx,
            0,  sy, 0,  ty,
            0,  0,  sz, tz,
            0,  0,  0,  1,
        } };
    }

    pub fn mul(a: Mat4, b: Mat4) Mat4 {
        var out: Mat4 = .{ .m = @splat(0.0) };
        for (0..4) |r| {
            for (0..4) |c| {
                out.m[r * 4 + c] =
                    a.m[r * 4 + 0] * b.m[0 * 4 + c] +
                    a.m[r * 4 + 1] * b.m[1 * 4 + c] +
                    a.m[r * 4 + 2] * b.m[2 * 4 + c] +
                    a.m[r * 4 + 3] * b.m[3 * 4 + c];
            }
        }
        return out;
    }

    pub inline fn mulVec3Point(self: Mat4, p: Vec3) Vec4 {
        return .{
            .x = self.m[0] * p.x + self.m[1] * p.y + self.m[2] * p.z + self.m[3],
            .y = self.m[4] * p.x + self.m[5] * p.y + self.m[6] * p.z + self.m[7],
            .z = self.m[8] * p.x + self.m[9] * p.y + self.m[10] * p.z + self.m[11],
            .w = self.m[12] * p.x + self.m[13] * p.y + self.m[14] * p.z + self.m[15],
        };
    }

    pub fn lookAt(eye: Vec3, target: Vec3, world_up: Vec3) Mat4 {
        // Right-handed view matrix with camera looking down -Z
        const fwd = target.sub(eye).normalize();
        const right = fwd.cross(world_up).normalize();
        const up = right.cross(fwd);
        return .{ .m = .{
            right.x, right.y, right.z, -right.dot(eye),
            up.x,    up.y,    up.z,    -up.dot(eye),
            -fwd.x,  -fwd.y,  -fwd.z,  fwd.dot(eye),
            0.0,     0.0,     0.0,     1.0,
        } };
    }

    pub fn perspective(fov_y_rad: f32, aspect: f32, near: f32, far: f32) Mat4 {
        // Maps z in [-near, -far] to NDC z in [0, 1]
        const f = 1.0 / @tan(fov_y_rad * 0.5);
        const inv_nf = 1.0 / (far - near);
        return .{ .m = .{
            f / aspect, 0.0, 0.0,              0.0,
            0.0,        f,   0.0,              0.0,
            0.0,        0.0, -far * inv_nf,    -far * near * inv_nf,
            0.0,        0.0, -1.0,             0.0,
        } };
    }
};

pub const Frustum = struct {
    // 6 normalized planes: nx*x + ny*y + nz*z + d >= 0 is inside
    px: [6]f32,
    py: [6]f32,
    pz: [6]f32,
    pd: [6]f32,

    pub fn fromViewProj(vp: Mat4) Frustum {
        // Row vectors of VP
        const r0 = [4]f32{ vp.m[0], vp.m[1], vp.m[2], vp.m[3] };
        const r1 = [4]f32{ vp.m[4], vp.m[5], vp.m[6], vp.m[7] };
        const r2 = [4]f32{ vp.m[8], vp.m[9], vp.m[10], vp.m[11] };
        const r3 = [4]f32{ vp.m[12], vp.m[13], vp.m[14], vp.m[15] };

        const raw = [6][4]f32{
            .{ r3[0] + r0[0], r3[1] + r0[1], r3[2] + r0[2], r3[3] + r0[3] }, // Left
            .{ r3[0] - r0[0], r3[1] - r0[1], r3[2] - r0[2], r3[3] - r0[3] }, // Right
            .{ r3[0] + r1[0], r3[1] + r1[1], r3[2] + r1[2], r3[3] + r1[3] }, // Bottom
            .{ r3[0] - r1[0], r3[1] - r1[1], r3[2] - r1[2], r3[3] - r1[3] }, // Top
            .{ r2[0], r2[1], r2[2], r2[3] },                                 // Near (z >= 0)
            .{ r3[0] - r2[0], r3[1] - r2[1], r3[2] - r2[2], r3[3] - r2[3] }, // Far  (z <= w)
        };

        var fr: Frustum = undefined;
        for (0..6) |i| {
            const len = @sqrt(raw[i][0] * raw[i][0] + raw[i][1] * raw[i][1] + raw[i][2] * raw[i][2]);
            const inv = if (len > 1e-8) 1.0 / len else 1.0;
            fr.px[i] = raw[i][0] * inv;
            fr.py[i] = raw[i][1] * inv;
            fr.pz[i] = raw[i][2] * inv;
            fr.pd[i] = raw[i][3] * inv;
        }
        return fr;
    }

    // SIMD 4-plane + 2-plane sphere-vs-frustum test
    pub inline fn intersectsSphere(self: *const Frustum, s: BoundingSphere) bool {
        const vx: F32x4 = @splat(s.center.x);
        const vy: F32x4 = @splat(s.center.y);
        const vz: F32x4 = @splat(s.center.z);
        const neg_r: F32x4 = @splat(-s.radius);

        const pnx = F32x4{ self.px[0], self.px[1], self.px[2], self.px[3] };
        const pny = F32x4{ self.py[0], self.py[1], self.py[2], self.py[3] };
        const pnz = F32x4{ self.pz[0], self.pz[1], self.pz[2], self.pz[3] };
        const pnd = F32x4{ self.pd[0], self.pd[1], self.pd[2], self.pd[3] };

        const dist4 = @mulAdd(F32x4, pnx, vx, @mulAdd(F32x4, pny, vy, @mulAdd(F32x4, pnz, vz, pnd)));
        const outside4 = dist4 < neg_r;
        if (@reduce(.Or, outside4)) return false;

        const d4 = self.px[4] * s.center.x + self.py[4] * s.center.y + self.pz[4] * s.center.z + self.pd[4];
        if (d4 < -s.radius) return false;
        const d5 = self.px[5] * s.center.x + self.py[5] * s.center.y + self.pz[5] * s.center.z + self.pd[5];
        if (d5 < -s.radius) return false;
        return true;
    }
};

// Garland-Heckbert Symmetric 4x4 Quadric Error Matrix (QEM)
pub const Quadric = struct {
    a00: f32,
    a01: f32,
    a02: f32,
    a03: f32,
    a11: f32,
    a12: f32,
    a13: f32,
    a22: f32,
    a23: f32,
    a33: f32,

    pub fn zero() Quadric {
        return .{
            .a00 = 0, .a01 = 0, .a02 = 0, .a03 = 0,
            .a11 = 0, .a12 = 0, .a13 = 0,
            .a22 = 0, .a23 = 0, .a33 = 0,
        };
    }

    pub fn fromPlane(nx: f32, ny: f32, nz: f32, d: f32, weight: f32) Quadric {
        return .{
            .a00 = nx * nx * weight,
            .a01 = nx * ny * weight,
            .a02 = nx * nz * weight,
            .a03 = nx * d * weight,
            .a11 = ny * ny * weight,
            .a12 = ny * nz * weight,
            .a13 = ny * d * weight,
            .a22 = nz * nz * weight,
            .a23 = nz * d * weight,
            .a33 = d * d * weight,
        };
    }

    pub fn add(self: Quadric, o: Quadric) Quadric {
        return .{
            .a00 = self.a00 + o.a00,
            .a01 = self.a01 + o.a01,
            .a02 = self.a02 + o.a02,
            .a03 = self.a03 + o.a03,
            .a11 = self.a11 + o.a11,
            .a12 = self.a12 + o.a12,
            .a13 = self.a13 + o.a13,
            .a22 = self.a22 + o.a22,
            .a23 = self.a23 + o.a23,
            .a33 = self.a33 + o.a33,
        };
    }

    pub fn eval(self: Quadric, v: Vec3) f32 {
        const val =
            self.a00 * v.x * v.x + 2.0 * self.a01 * v.x * v.y + 2.0 * self.a02 * v.x * v.z + 2.0 * self.a03 * v.x +
            self.a11 * v.y * v.y + 2.0 * self.a12 * v.y * v.z + 2.0 * self.a13 * v.y +
            self.a22 * v.z * v.z + 2.0 * self.a23 * v.z +
            self.a33;
        return if (val > 0.0) val else 0.0;
    }

    // Solve 3x3 linear system for optimal QEM position, falling back to best of (v0, v1, mid)
    pub fn optimalPoint(self: Quadric, v0: Vec3, v1: Vec3) struct { pos: Vec3, err: f32 } {
        const det =
            self.a00 * (self.a11 * self.a22 - self.a12 * self.a12) -
            self.a01 * (self.a01 * self.a22 - self.a12 * self.a02) +
            self.a02 * (self.a01 * self.a12 - self.a11 * self.a02);

        const mid = v0.add(v1).scale(0.5);
        var best_p = mid;
        var best_e = self.eval(mid);

        const e0 = self.eval(v0);
        if (e0 < best_e) {
            best_e = e0;
            best_p = v0;
        }
        const e1 = self.eval(v1);
        if (e1 < best_e) {
            best_e = e1;
            best_p = v1;
        }

        if (@abs(det) > 1e-6) {
            const inv_det = 1.0 / det;
            const c00 = self.a11 * self.a22 - self.a12 * self.a12;
            const c01 = self.a02 * self.a12 - self.a01 * self.a22;
            const c02 = self.a01 * self.a12 - self.a02 * self.a11;
            const c11 = self.a00 * self.a22 - self.a02 * self.a02;
            const c12 = self.a01 * self.a02 - self.a00 * self.a12;
            const c22 = self.a00 * self.a11 - self.a01 * self.a01;

            const px = -(c00 * self.a03 + c01 * self.a13 + c02 * self.a23) * inv_det;
            const py = -(c01 * self.a03 + c11 * self.a13 + c12 * self.a23) * inv_det;
            const pz = -(c02 * self.a03 + c12 * self.a13 + c22 * self.a23) * inv_det;
            const cand = Vec3.init(px, py, pz);

            // Guard against ill-conditioned spikes far from the edge segment
            const edge_len2 = @max(v1.sub(v0).lenSq(), 1e-4);
            if (cand.sub(mid).lenSq() <= 2.25 * edge_len2) {
                const ec = self.eval(cand);
                if (ec < best_e) {
                    best_e = ec;
                    best_p = cand;
                }
            }
        }
        return .{ .pos = best_p, .err = best_e };
    }
};

pub fn expandBits10(v_in: u32) u32 {
    var v = v_in & 0x3FF;
    v = (v | (v << 16)) & 0x030000FF;
    v = (v | (v << 8)) & 0x0300F00F;
    v = (v | (v << 4)) & 0x030C30C3;
    v = (v | (v << 2)) & 0x09249249;
    return v;
}

pub fn morton3D(x: f32, y: f32, z: f32) u32 {
    const cx = std.math.clamp(x * 1023.0, 0.0, 1023.0);
    const cy = std.math.clamp(y * 1023.0, 0.0, 1023.0);
    const cz = std.math.clamp(z * 1023.0, 0.0, 1023.0);
    return (expandBits10(@intFromFloat(cx)) << 2) |
        (expandBits10(@intFromFloat(cy)) << 1) |
        expandBits10(@intFromFloat(cz));
}
