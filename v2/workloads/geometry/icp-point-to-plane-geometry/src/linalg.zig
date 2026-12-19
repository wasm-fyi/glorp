const std = @import("std");

pub const Vec4 = @Vector(4, f64);
pub const Vec4f = @Vector(4, f32);

pub inline fn vec3(x: f64, y: f64, z: f64) Vec4 {
    return .{ x, y, z, 0.0 };
}

pub inline fn dot3(a: Vec4, b: Vec4) f64 {
    const p = a * b;
    return p[0] + p[1] + p[2];
}

pub inline fn cross3(a: Vec4, b: Vec4) Vec4 {
    const a_yzx = @shuffle(f64, a, a, [4]i32{ 1, 2, 0, 3 });
    const b_zxy = @shuffle(f64, b, b, [4]i32{ 2, 0, 1, 3 });
    const a_zxy = @shuffle(f64, a, a, [4]i32{ 2, 0, 1, 3 });
    const b_yzx = @shuffle(f64, b, b, [4]i32{ 1, 2, 0, 3 });
    return a_yzx * b_zxy - a_zxy * b_yzx;
}

pub const Transform = struct {
    rows: [3]Vec4,
    t: Vec4,

    pub fn identity() Transform {
        return .{
            .rows = .{
                vec3(1.0, 0.0, 0.0),
                vec3(0.0, 1.0, 0.0),
                vec3(0.0, 0.0, 1.0),
            },
            .t = vec3(0.0, 0.0, 0.0),
        };
    }

    pub fn apply(self: Transform, p: Vec4) Vec4 {
        return vec3(
            dot3(self.rows[0], p),
            dot3(self.rows[1], p),
            dot3(self.rows[2], p),
        ) + self.t;
    }

    pub fn rotate(self: Transform, v: Vec4) Vec4 {
        return vec3(
            dot3(self.rows[0], v),
            dot3(self.rows[1], v),
            dot3(self.rows[2], v),
        );
    }

    pub fn mul(a: Transform, b: Transform) Transform {
        // Columns of b's rotation:
        const b_col0 = vec3(b.rows[0][0], b.rows[1][0], b.rows[2][0]);
        const b_col1 = vec3(b.rows[0][1], b.rows[1][1], b.rows[2][1]);
        const b_col2 = vec3(b.rows[0][2], b.rows[1][2], b.rows[2][2]);
        var out: Transform = undefined;
        for (0..3) |r| {
            out.rows[r] = vec3(
                dot3(a.rows[r], b_col0),
                dot3(a.rows[r], b_col1),
                dot3(a.rows[r], b_col2),
            );
        }
        out.t = a.apply(b.t);
        return out;
    }
};

/// Exponential map se(3) -> SE(3) for 6-DOF twist [wx, wy, wz, vx, vy, vz]
pub fn se3Exp(twist: [6]f64) Transform {
    const wx = twist[0];
    const wy = twist[1];
    const wz = twist[2];
    const vx = twist[3];
    const vy = twist[4];
    const vz = twist[5];

    const theta2 = wx * wx + wy * wy + wz * wz;
    const theta = @sqrt(theta2);

    var a: f64 = undefined;
    var b: f64 = undefined;
    var c: f64 = undefined;
    if (theta < 1.0e-7) {
        a = 1.0 - theta2 / 6.0;
        b = 0.5 - theta2 / 24.0;
        c = 1.0 / 6.0 - theta2 / 120.0;
    } else {
        const s = @sin(theta);
        const co = @cos(theta);
        a = s / theta;
        b = (1.0 - co) / theta2;
        c = (1.0 - a) / theta2;
    }

    // Skew matrix W and W^2
    const w00: f64 = 0.0;
    const w01: f64 = -wz;
    const w02: f64 = wy;
    const w10: f64 = wz;
    const w11: f64 = 0.0;
    const w12: f64 = -wx;
    const w20: f64 = -wy;
    const w21: f64 = wx;
    const w22: f64 = 0.0;

    const ww00 = -(wy * wy + wz * wz);
    const ww01 = wx * wy;
    const ww02 = wx * wz;
    const ww10 = wx * wy;
    const ww11 = -(wx * wx + wz * wz);
    const ww12 = wy * wz;
    const ww20 = wx * wz;
    const ww21 = wy * wz;
    const ww22 = -(wx * wx + wy * wy);

    const r0 = vec3(1.0 + a * w00 + b * ww00, a * w01 + b * ww01, a * w02 + b * ww02);
    const r1 = vec3(a * w10 + b * ww10, 1.0 + a * w11 + b * ww11, a * w12 + b * ww12);
    const r2 = vec3(a * w20 + b * ww20, a * w21 + b * ww21, 1.0 + a * w22 + b * ww22);

    // Left Jacobian V = I + b*W + c*W^2
    const tx = (1.0 + b * w00 + c * ww00) * vx + (b * w01 + c * ww01) * vy + (b * w02 + c * ww02) * vz;
    const ty = (b * w10 + c * ww10) * vx + (1.0 + b * w11 + c * ww11) * vy + (b * w12 + c * ww12) * vz;
    const tz = (b * w20 + c * ww20) * vx + (b * w21 + c * ww21) * vy + (1.0 + b * w22 + c * ww22) * vz;

    return .{
        .rows = .{ r0, r1, r2 },
        .t = vec3(tx, ty, tz),
    };
}

/// Solves 6x6 symmetric positive-definite linear system A*x = b via LL^T Cholesky
/// with adaptive Tikhonov damping fallback.
pub fn solveCholesky6x6(a_in: *const [6][6]f64, b_in: *const [6]f64, out_x: *[6]f64) bool {
    var damp: f64 = 1.0e-7;
    var attempt: usize = 0;
    while (attempt < 5) : (attempt += 1) {
        var L = std.mem.zeroes([6][6]f64);
        var ok = true;
        for (0..6) |i| {
            for (0..(i + 1)) |j| {
                var sum = a_in[i][j];
                if (i == j) sum += damp * (1.0 + @abs(a_in[i][i]));
                for (0..j) |k| {
                    sum -= L[i][k] * L[j][k];
                }
                if (i == j) {
                    if (sum <= 1.0e-15) {
                        ok = false;
                        break;
                    }
                    L[i][j] = @sqrt(sum);
                } else {
                    L[i][j] = sum / L[j][j];
                }
            }
            if (!ok) break;
        }
        if (ok) {
            var y: [6]f64 = undefined;
            for (0..6) |i| {
                var s = b_in[i];
                for (0..i) |k| s -= L[i][k] * y[k];
                y[i] = s / L[i][i];
            }
            var idx: usize = 6;
            while (idx > 0) {
                idx -= 1;
                var s = y[idx];
                for ((idx + 1)..6) |k| s -= L[k][idx] * out_x[k];
                out_x[idx] = s / L[idx][idx];
            }
            return true;
        }
        damp *= 100.0;
    }
    return false;
}
