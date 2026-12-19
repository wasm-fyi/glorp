const std = @import("std");

pub const Vec4d = @Vector(4, f64);

/// Column-major 3x3 matrix stored as 3 columns of f64[3]
pub const Mat3 = struct {
    c: [3][3]f64,

    pub fn identity() Mat3 {
        return .{ .c = .{
            .{ 1.0, 0.0, 0.0 },
            .{ 0.0, 1.0, 0.0 },
            .{ 0.0, 0.0, 1.0 },
        } };
    }

    pub inline fn get(self: Mat3, r: usize, col: usize) f64 {
        return self.c[col][r];
    }

    pub inline fn set(self: *Mat3, r: usize, col: usize, v: f64) void {
        self.c[col][r] = v;
    }

    pub fn mul(a: Mat3, b: Mat3) Mat3 {
        var out: Mat3 = undefined;
        inline for (0..3) |col| {
            const b0 = b.c[col][0];
            const b1 = b.c[col][1];
            const b2 = b.c[col][2];
            inline for (0..3) |row| {
                out.c[col][row] = a.c[0][row] * b0 + a.c[1][row] * b1 + a.c[2][row] * b2;
            }
        }
        return out;
    }

    pub fn mulTransposeRight(a: Mat3, b: Mat3) Mat3 {
        // A * B^T
        var out: Mat3 = undefined;
        inline for (0..3) |col| {
            inline for (0..3) |row| {
                out.c[col][row] = a.c[0][row] * b.c[0][col] + a.c[1][row] * b.c[1][col] + a.c[2][row] * b.c[2][col];
            }
        }
        return out;
    }

    pub fn mulTransposeLeft(a: Mat3, b: Mat3) Mat3 {
        // A^T * B
        var out: Mat3 = undefined;
        inline for (0..3) |col| {
            inline for (0..3) |row| {
                out.c[col][row] = a.c[row][0] * b.c[col][0] + a.c[row][1] * b.c[col][1] + a.c[row][2] * b.c[col][2];
            }
        }
        return out;
    }

    pub fn det(m: Mat3) f64 {
        return m.c[0][0] * (m.c[1][1] * m.c[2][2] - m.c[2][1] * m.c[1][2]) -
            m.c[1][0] * (m.c[0][1] * m.c[2][2] - m.c[2][1] * m.c[0][2]) +
            m.c[2][0] * (m.c[0][1] * m.c[1][2] - m.c[1][1] * m.c[0][2]);
    }

    pub fn invert(m: Mat3) Mat3 {
        const d = m.det();
        const inv_d = 1.0 / d;
        var out: Mat3 = undefined;
        out.c[0][0] = (m.c[1][1] * m.c[2][2] - m.c[2][1] * m.c[1][2]) * inv_d;
        out.c[0][1] = (m.c[2][1] * m.c[0][2] - m.c[0][1] * m.c[2][2]) * inv_d;
        out.c[0][2] = (m.c[0][1] * m.c[1][2] - m.c[1][1] * m.c[0][2]) * inv_d;

        out.c[1][0] = (m.c[2][0] * m.c[1][2] - m.c[1][0] * m.c[2][2]) * inv_d;
        out.c[1][1] = (m.c[0][0] * m.c[2][2] - m.c[2][0] * m.c[0][2]) * inv_d;
        out.c[1][2] = (m.c[1][0] * m.c[0][2] - m.c[0][0] * m.c[1][2]) * inv_d;

        out.c[2][0] = (m.c[1][0] * m.c[2][1] - m.c[2][0] * m.c[1][1]) * inv_d;
        out.c[2][1] = (m.c[2][0] * m.c[0][1] - m.c[0][0] * m.c[2][1]) * inv_d;
        out.c[2][2] = (m.c[0][0] * m.c[1][1] - m.c[1][0] * m.c[0][1]) * inv_d;
        return out;
    }

    pub fn frobNormSqDiff(a: Mat3, b: Mat3) f64 {
        var acc: f64 = 0.0;
        inline for (0..3) |col| {
            inline for (0..3) |row| {
                const diff = a.c[col][row] - b.c[col][row];
                acc += diff * diff;
            }
        }
        return acc;
    }
};

pub const SignedSvd3 = struct {
    u: Mat3,
    s: [3]f64,
    v: Mat3,
};

inline fn givensJacobi(a_pp: f64, a_qq: f64, a_pq: f64) struct { c: f64, s: f64 } {
    if (@abs(a_pq) <= 1.0e-15 * (@abs(a_pp) + @abs(a_qq))) {
        return .{ .c = 1.0, .s = 0.0 };
    }
    const tau = (a_qq - a_pp) / (2.0 * a_pq);
    const t = if (tau >= 0.0)
        1.0 / (tau + @sqrt(1.0 + tau * tau))
    else
        -1.0 / (-tau + @sqrt(1.0 + tau * tau));
    const c = 1.0 / @sqrt(1.0 + t * t);
    const s = t * c;
    return .{ .c = c, .s = s };
}

inline fn applySymmetricJacobi(s_mat: *[3][3]f64, v: *Mat3, comptime p: usize, comptime q: usize) void {
    const rot = givensJacobi(s_mat[p][p], s_mat[q][q], s_mat[p][q]);
    const c = rot.c;
    const s = rot.s;
    if (s == 0.0) return;

    const app = s_mat[p][p];
    const aqq = s_mat[q][q];
    const apq = s_mat[p][q];

    s_mat[p][p] = c * c * app - 2.0 * s * c * apq + s * s * aqq;
    s_mat[q][q] = s * s * app + 2.0 * s * c * apq + c * c * aqq;
    s_mat[p][q] = 0.0;
    s_mat[q][p] = 0.0;

    const r = 3 - p - q;
    const arp = s_mat[r][p];
    const arq = s_mat[r][q];
    const new_rp = c * arp - s * arq;
    const new_rq = s * arp + c * arq;
    s_mat[r][p] = new_rp;
    s_mat[p][r] = new_rp;
    s_mat[r][q] = new_rq;
    s_mat[q][r] = new_rq;

    // Accumulate right eigenvector rotation into V
    inline for (0..3) |row| {
        const vp = v.c[p][row];
        const vq = v.c[q][row];
        v.c[p][row] = c * vp - s * vq;
        v.c[q][row] = s * vp + c * vq;
    }
}

inline fn givensQR(a: f64, b: f64) struct { c: f64, s: f64 } {
    if (b == 0.0) return .{ .c = 1.0, .s = 0.0 };
    if (@abs(b) > @abs(a)) {
        const t = -a / b;
        const s = 1.0 / @sqrt(1.0 + t * t);
        return .{ .c = s * t, .s = s };
    } else {
        const t = -b / a;
        const c = 1.0 / @sqrt(1.0 + t * t);
        return .{ .c = c, .s = c * t };
    }
}

inline fn applyLeftGivens(b_mat: *Mat3, u_mat: *Mat3, comptime r0: usize, comptime r1: usize, col_pivot: usize) void {
    const rot = givensQR(b_mat.c[col_pivot][r0], b_mat.c[col_pivot][r1]);
    const c = rot.c;
    const s = rot.s;
    // Left-multiply B by G^T: [ c  -s; s  c ] on rows (r0, r1)
    inline for (0..3) |col| {
        const x0 = b_mat.c[col][r0];
        const x1 = b_mat.c[col][r1];
        b_mat.c[col][r0] = c * x0 - s * x1;
        b_mat.c[col][r1] = s * x0 + c * x1;
    }
    // Right-multiply U by G on columns (r0, r1)
    inline for (0..3) |row| {
        const uv0 = u_mat.c[r0][row];
        const uv1 = u_mat.c[r1][row];
        u_mat.c[r0][row] = c * uv0 - s * uv1;
        u_mat.c[r1][row] = s * uv0 + c * uv1;
    }
}

/// Computes the exact 3x3 Signed Singular Value Decomposition F = U * diag(s) * V^T
/// with det(U) = +1 and det(V) = +1 (Irving et al. 2004 / McAdams et al. 2011).
pub fn signedSvd3(f: Mat3) SignedSvd3 {
    // 1. Form symmetric S = F^T * F
    const ft_f = Mat3.mulTransposeLeft(f, f);
    var sym: [3][3]f64 = .{
        .{ ft_f.c[0][0], ft_f.c[1][0], ft_f.c[2][0] },
        .{ ft_f.c[0][1], ft_f.c[1][1], ft_f.c[2][1] },
        .{ ft_f.c[0][2], ft_f.c[1][2], ft_f.c[2][2] },
    };

    var v = Mat3.identity();
    // 6 cyclic Jacobi sweeps converge 3x3 symmetric eigenproblem to ~1e-15
    for (0..6) |_| {
        applySymmetricJacobi(&sym, &v, 0, 1);
        applySymmetricJacobi(&sym, &v, 0, 2);
        applySymmetricJacobi(&sym, &v, 1, 2);
    }

    // 2. Compute B = F * V and sort columns by descending squared norm
    var b = Mat3.mul(f, v);
    var norms: [3]f64 = .{
        b.c[0][0] * b.c[0][0] + b.c[0][1] * b.c[0][1] + b.c[0][2] * b.c[0][2],
        b.c[1][0] * b.c[1][0] + b.c[1][1] * b.c[1][1] + b.c[1][2] * b.c[1][2],
        b.c[2][0] * b.c[2][0] + b.c[2][1] * b.c[2][1] + b.c[2][2] * b.c[2][2],
    };

    // Sort 3 columns while maintaining det(V) = +1 by negating a column on each swap
    inline for (0..3) |pass| {
        const p0: usize = if (pass == 1) 1 else 0;
        const p1: usize = p0 + 1;
        if (norms[p0] < norms[p1]) {
            const tn = norms[p0];
            norms[p0] = norms[p1];
            norms[p1] = tn;
            inline for (0..3) |row| {
                const tb = b.c[p0][row];
                b.c[p0][row] = b.c[p1][row];
                b.c[p1][row] = -tb;
                const tv = v.c[p0][row];
                v.c[p0][row] = v.c[p1][row];
                v.c[p1][row] = -tv;
            }
        }
    }

    // Ensure det(V) > 0
    if (v.det() < 0.0) {
        inline for (0..3) |row| {
            v.c[2][row] = -v.c[2][row];
            b.c[2][row] = -b.c[2][row];
        }
    }

    // 3. Givens QR decomposition of B = U * R (since columns of B are orthogonal, R is diagonal!)
    var u = Mat3.identity();
    applyLeftGivens(&b, &u, 0, 1, 0);
    applyLeftGivens(&b, &u, 0, 2, 0);
    applyLeftGivens(&b, &u, 1, 2, 1);

    var s: [3]f64 = .{ b.c[0][0], b.c[1][1], b.c[2][2] };

    // Keep s[0], s[1] >= 0 while preserving det(U) = +1; push sign of det(F) onto s[2]
    if (s[0] < 0.0) {
        s[0] = -s[0];
        s[2] = -s[2];
        inline for (0..3) |row| {
            u.c[0][row] = -u.c[0][row];
            u.c[2][row] = -u.c[2][row];
        }
    }
    if (s[1] < 0.0) {
        s[1] = -s[1];
        s[2] = -s[2];
        inline for (0..3) |row| {
            u.c[1][row] = -u.c[1][row];
            u.c[2][row] = -u.c[2][row];
        }
    }

    return .{ .u = u, .s = s, .v = v };
}

/// Bouaziz et al. (2014) / Liu et al. (2017) Projective Dynamics local element projection:
/// Projects F onto a blended Co-Rotational + Volume-Preserving Strain-Limiting manifold.
pub fn projectElasticTarget(f: Mat3, sigma_min: f64, sigma_max: f64, vol_weight: f64) struct { target: Mat3, det_f: f64, energy: f64 } {
    const svd = signedSvd3(f);
    const det_f = svd.s[0] * svd.s[1] * svd.s[2];

    // 1. Clamp singular values for strain-limiting manifold
    var s_proj: [3]f64 = .{
        @min(@max(svd.s[0], sigma_min), sigma_max),
        @min(@max(svd.s[1], sigma_min), sigma_max),
        @min(@max(svd.s[2], sigma_min), sigma_max),
    };

    // 2. Newton projection step toward volume preservation C(s) = s0*s1*s2 - 1 = 0
    if (vol_weight > 0.0) {
        for (0..3) |_| {
            const c_val = s_proj[0] * s_proj[1] * s_proj[2] - 1.0;
            const g0 = s_proj[1] * s_proj[2];
            const g1 = s_proj[0] * s_proj[2];
            const g2 = s_proj[0] * s_proj[1];
            const g_norm2 = g0 * g0 + g1 * g1 + g2 * g2 + 1.0e-12;
            const step = vol_weight * (c_val / g_norm2);
            s_proj[0] = @min(@max(s_proj[0] - step * g0, sigma_min), sigma_max);
            s_proj[1] = @min(@max(s_proj[1] - step * g1, sigma_min), sigma_max);
            s_proj[2] = @min(@max(s_proj[2] - step * g2, sigma_min), sigma_max);
        }
    }

    // 3. Reconstruct projected target P = U * diag(s_proj) * V^T
    var us = svd.u;
    inline for (0..3) |col| {
        const sv = s_proj[col];
        inline for (0..3) |row| {
            us.c[col][row] *= sv;
        }
    }
    const target = Mat3.mulTransposeRight(us, svd.v);

    // Co-rotational + volume-preservation strain energy density
    const d0 = svd.s[0] - s_proj[0];
    const d1 = svd.s[1] - s_proj[1];
    const d2 = svd.s[2] - s_proj[2];
    const energy = 0.5 * (d0 * d0 + d1 * d1 + d2 * d2);

    return .{ .target = target, .det_f = det_f, .energy = energy };
}
