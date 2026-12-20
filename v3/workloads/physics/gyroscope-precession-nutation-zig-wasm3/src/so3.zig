const std = @import("std");

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,

    pub fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub fn scale(a: Vec3, s: f64) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub fn dot(a: Vec3, b: Vec3) f64 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }

    pub fn norm(a: Vec3) f64 {
        return @sqrt(a.dot(a));
    }
};

// 3x3 row-major SO(3) rotation matrix mapping body frame -> world frame.
pub const Mat3 = struct {
    m: [9]f64,

    pub fn identity() Mat3 {
        return .{ .m = .{
            1.0, 0.0, 0.0,
            0.0, 1.0, 0.0,
            0.0, 0.0, 1.0,
        } };
    }

    pub fn fromAxisAngle(axis: Vec3, angle: f64) Mat3 {
        const len = axis.norm();
        if (len < 1e-14) return identity();
        const ux = axis.x / len;
        const uy = axis.y / len;
        const uz = axis.z / len;
        const c = @cos(angle);
        const s = @sin(angle);
        const omc = 1.0 - c;
        return .{ .m = .{
            c + ux * ux * omc,      ux * uy * omc - uz * s, ux * uz * omc + uy * s,
            uy * ux * omc + uz * s, c + uy * uy * omc,      uy * uz * omc - ux * s,
            uz * ux * omc - uy * s, uz * uy * omc + ux * s, c + uz * uz * omc,
        } };
    }

    pub fn expMap(theta: Vec3) Mat3 {
        const ang = theta.norm();
        if (ang < 1e-10) {
            // 2nd-order Taylor expansion of exp(skew(theta)) = I + [theta] + 0.5*[theta]^2
            const x = theta.x;
            const y = theta.y;
            const z = theta.z;
            const xx = x * x;
            const yy = y * y;
            const zz = z * z;
            const xy = x * y;
            const xz = x * z;
            const yz = y * z;
            return .{ .m = .{
                1.0 - 0.5 * (yy + zz), -z + 0.5 * xy,         y + 0.5 * xz,
                z + 0.5 * xy,          1.0 - 0.5 * (xx + zz), -x + 0.5 * yz,
                -y + 0.5 * xz,         x + 0.5 * yz,          1.0 - 0.5 * (xx + yy),
            } };
        }
        return fromAxisAngle(theta.scale(1.0 / ang), ang);
    }

    pub fn mul(a: Mat3, b: Mat3) Mat3 {
        var out: [9]f64 = undefined;
        for (0..3) |r| {
            for (0..3) |c| {
                out[r * 3 + c] = a.m[r * 3 + 0] * b.m[0 * 3 + c] +
                    a.m[r * 3 + 1] * b.m[1 * 3 + c] +
                    a.m[r * 3 + 2] * b.m[2 * 3 + c];
            }
        }
        return .{ .m = out };
    }

    pub fn mulVec(a: Mat3, v: Vec3) Vec3 {
        return .{
            .x = a.m[0] * v.x + a.m[1] * v.y + a.m[2] * v.z,
            .y = a.m[3] * v.x + a.m[4] * v.y + a.m[5] * v.z,
            .z = a.m[6] * v.x + a.m[7] * v.y + a.m[8] * v.z,
        };
    }

    pub fn mulTVec(a: Mat3, v: Vec3) Vec3 {
        return .{
            .x = a.m[0] * v.x + a.m[3] * v.y + a.m[6] * v.z,
            .y = a.m[1] * v.x + a.m[4] * v.y + a.m[7] * v.z,
            .z = a.m[2] * v.x + a.m[5] * v.y + a.m[8] * v.z,
        };
    }

    pub fn orthonormalize(a: Mat3) Mat3 {
        // Gram-Schmidt on columns (c0, c1, c2 = c0 x c1)
        const c0_raw = Vec3{ .x = a.m[0], .y = a.m[3], .z = a.m[6] };
        const c1_raw = Vec3{ .x = a.m[1], .y = a.m[4], .z = a.m[7] };
        const c0 = c0_raw.scale(1.0 / c0_raw.norm());
        const c1_orth = c1_raw.sub(c0.scale(c0.dot(c1_raw)));
        const c1 = c1_orth.scale(1.0 / c1_orth.norm());
        const c2 = c0.cross(c1);
        return .{ .m = .{
            c0.x, c1.x, c2.x,
            c0.y, c1.y, c2.y,
            c0.z, c1.z, c2.z,
        } };
    }

    pub fn orthoError(a: Mat3) f64 {
        var max_err: f64 = 0.0;
        for (0..3) |i| {
            for (0..3) |j| {
                const dot_ij = a.m[0 * 3 + i] * a.m[0 * 3 + j] +
                    a.m[1 * 3 + i] * a.m[1 * 3 + j] +
                    a.m[2 * 3 + i] * a.m[2 * 3 + j];
                const target: f64 = if (i == j) 1.0 else 0.0;
                const err = @abs(dot_ij - target);
                if (err > max_err) max_err = err;
            }
        }
        return max_err;
    }
};
