const std = @import("std");

pub const Vec4 = @Vector(4, f64);
pub const Vec4f = @Vector(4, f32);

pub inline fn vec3(x: f64, y: f64, z: f64) Vec4 {
    return Vec4{ x, y, z, 0.0 };
}

pub inline fn dot3(a: Vec4, b: Vec4) f64 {
    const p = a * b;
    return p[0] + p[1] + p[2];
}

pub inline fn normSq3(a: Vec4) f64 {
    return dot3(a, a);
}

pub inline fn norm3(a: Vec4) f64 {
    const d2 = normSq3(a);
    return if (d2 > 0.0) @sqrt(d2) else 0.0;
}

pub inline fn cross3(a: Vec4, b: Vec4) Vec4 {
    return Vec4{
        a[1] * b[2] - a[2] * b[1],
        a[2] * b[0] - a[0] * b[2],
        a[0] * b[1] - a[1] * b[0],
        0.0,
    };
}

pub const Mat3 = struct {
    rows: [3]Vec4,

    pub fn ident() Mat3 {
        return .{ .rows = .{
            vec3(1.0, 0.0, 0.0),
            vec3(0.0, 1.0, 0.0),
            vec3(0.0, 0.0, 1.0),
        } };
    }

    pub fn fromEulerZYX(roll: f64, pitch: f64, yaw: f64) Mat3 {
        const cr = @cos(roll);
        const sr = @sin(roll);
        const cp = @cos(pitch);
        const sp = @sin(pitch);
        const cy = @cos(yaw);
        const sy = @sin(yaw);

        return .{ .rows = .{
            vec3(cy * cp, cy * sp * sr - sy * cr, cy * sp * cr + sy * sr),
            vec3(sy * cp, sy * sp * sr + cy * cr, sy * sp * cr - cy * sr),
            vec3(-sp, cp * sr, cp * cr),
        } };
    }

    pub inline fn mulVec(self: Mat3, v: Vec4) Vec4 {
        return vec3(
            dot3(self.rows[0], v),
            dot3(self.rows[1], v),
            dot3(self.rows[2], v),
        );
    }

    pub fn mul(self: Mat3, other: Mat3) Mat3 {
        const c0 = vec3(other.rows[0][0], other.rows[1][0], other.rows[2][0]);
        const c1 = vec3(other.rows[0][1], other.rows[1][1], other.rows[2][1]);
        const c2 = vec3(other.rows[0][2], other.rows[1][2], other.rows[2][2]);
        return .{ .rows = .{
            vec3(dot3(self.rows[0], c0), dot3(self.rows[0], c1), dot3(self.rows[0], c2)),
            vec3(dot3(self.rows[1], c0), dot3(self.rows[1], c1), dot3(self.rows[1], c2)),
            vec3(dot3(self.rows[2], c0), dot3(self.rows[2], c1), dot3(self.rows[2], c2)),
        } };
    }

    /// SO(3) exponential map exp([w]_x) using Rodrigues formula.
    pub fn expSO3(w: Vec4) Mat3 {
        const theta2 = normSq3(w);
        if (theta2 < 1e-18) {
            // First-order skew + re-orthonormalization
            var m = Mat3{ .rows = .{
                vec3(1.0, -w[2], w[1]),
                vec3(w[2], 1.0, -w[0]),
                vec3(-w[1], w[0], 1.0),
            } };
            m.orthonormalize();
            return m;
        }
        const theta = @sqrt(theta2);
        const k = w / @as(Vec4, @splat(theta));
        const s = @sin(theta);
        const one_m_c = 1.0 - @cos(theta);
        const kx = k[0];
        const ky = k[1];
        const kz = k[2];

        var m = Mat3{ .rows = .{
            vec3(
                1.0 + one_m_c * (kx * kx - 1.0),
                -kz * s + one_m_c * kx * ky,
                ky * s + one_m_c * kx * kz,
            ),
            vec3(
                kz * s + one_m_c * kx * ky,
                1.0 + one_m_c * (ky * ky - 1.0),
                -kx * s + one_m_c * ky * kz,
            ),
            vec3(
                -ky * s + one_m_c * kx * kz,
                kx * s + one_m_c * ky * kz,
                1.0 + one_m_c * (kz * kz - 1.0),
            ),
        } };
        m.orthonormalize();
        return m;
    }

    pub fn orthonormalize(self: *Mat3) void {
        const r0 = self.rows[0] / @as(Vec4, @splat(norm3(self.rows[0])));
        var r1 = self.rows[1] - r0 * @as(Vec4, @splat(dot3(r0, self.rows[1])));
        r1 = r1 / @as(Vec4, @splat(norm3(r1)));
        const r2 = cross3(r0, r1);
        self.rows[0] = r0;
        self.rows[1] = r1;
        self.rows[2] = r2;
    }
};

/// Solve 6x6 linear system A*x = b using partial pivoting and SIMD @Vector(4, f64) row elimination.
/// Returns determinant of A (0.0 if singular).
pub fn solveLinear6x6(a_in: *const [6][6]f64, b_in: *const [6]f64, x_out: *[6]f64) f64 {
    // Store each row as 8 doubles (2 x Vec4) for clean SIMD row elimination
    var rows: [6][8]f64 = @splat(@as([8]f64, @splat(0.0)));
    var rhs: [6]f64 = undefined;
    @memcpy(&rhs, b_in);
    for (0..6) |i| {
        @memcpy(rows[i][0..6], &a_in[i]);
    }

    var det: f64 = 1.0;

    for (0..6) |k| {
        var piv = k;
        var max_v = @abs(rows[k][k]);
        for (k + 1..6) |i| {
            const v = @abs(rows[i][k]);
            if (v > max_v) {
                max_v = v;
                piv = i;
            }
        }
        if (max_v < 1e-12) return 0.0;

        if (piv != k) {
            var tmp_row: [8]f64 = undefined;
            @memcpy(&tmp_row, &rows[k]);
            @memcpy(&rows[k], &rows[piv]);
            @memcpy(&rows[piv], &tmp_row);
            const tb = rhs[k];
            rhs[k] = rhs[piv];
            rhs[piv] = tb;
            det = -det;
        }

        const diag = rows[k][k];
        det *= diag;
        const inv_diag = 1.0 / diag;

        const rk_lo: Vec4 = rows[k][0..4].*;
        const rk_hi: Vec4 = rows[k][4..8].*;

        for (k + 1..6) |i| {
            const factor = rows[i][k] * inv_diag;
            if (factor == 0.0) continue;
            const vf: Vec4 = @splat(factor);
            const ri_lo: Vec4 = rows[i][0..4].*;
            const ri_hi: Vec4 = rows[i][4..8].*;
            rows[i][0..4].* = ri_lo - vf * rk_lo;
            rows[i][4..8].* = ri_hi - vf * rk_hi;
            rows[i][k] = 0.0;
            rhs[i] -= factor * rhs[k];
        }
    }

    var i: usize = 6;
    while (i > 0) {
        i -= 1;
        var sum = rhs[i];
        for (i + 1..6) |j| {
            sum -= rows[i][j] * x_out[j];
        }
        x_out[i] = sum / rows[i][i];
    }
    return det;
}
