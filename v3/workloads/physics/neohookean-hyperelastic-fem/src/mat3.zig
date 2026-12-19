const std = @import("std");

pub const Vec3 = struct {
    x: f64,
    y: f64,
    z: f64,

    pub inline fn init(x: f64, y: f64, z: f64) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub inline fn scale(a: Vec3, s: f64) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub inline fn dot(a: Vec3, b: Vec3) f64 {
        return a.x * b.x + a.y * b.y + a.z * b.z;
    }

    pub inline fn cross(a: Vec3, b: Vec3) Vec3 {
        return .{
            .x = a.y * b.z - a.z * b.y,
            .y = a.z * b.x - a.x * b.z,
            .z = a.x * b.y - a.y * b.x,
        };
    }
};

/// Row-major 3x3 f64 matrix
pub const Mat3 = struct {
    m: [9]f64,

    pub inline fn identity() Mat3 {
        return .{ .m = .{
            1, 0, 0,
            0, 1, 0,
            0, 0, 1,
        } };
    }

    pub inline fn zero() Mat3 {
        return .{ .m = @splat(0.0) };
    }

    pub inline fn fromCols(c0: Vec3, c1: Vec3, c2: Vec3) Mat3 {
        return .{ .m = .{
            c0.x, c1.x, c2.x,
            c0.y, c1.y, c2.y,
            c0.z, c1.z, c2.z,
        } };
    }

    pub inline fn mul(a: Mat3, b: Mat3) Mat3 {
        var r: Mat3 = undefined;
        inline for (0..3) |i| {
            const row = i * 3;
            const a0 = a.m[row + 0];
            const a1 = a.m[row + 1];
            const a2 = a.m[row + 2];
            r.m[row + 0] = a0 * b.m[0] + a1 * b.m[3] + a2 * b.m[6];
            r.m[row + 1] = a0 * b.m[1] + a1 * b.m[4] + a2 * b.m[7];
            r.m[row + 2] = a0 * b.m[2] + a1 * b.m[5] + a2 * b.m[8];
        }
        return r;
    }

    pub inline fn mulTransB(a: Mat3, b: Mat3) Mat3 {
        var r: Mat3 = undefined;
        inline for (0..3) |i| {
            const row = i * 3;
            const a0 = a.m[row + 0];
            const a1 = a.m[row + 1];
            const a2 = a.m[row + 2];
            r.m[row + 0] = a0 * b.m[0] + a1 * b.m[1] + a2 * b.m[2];
            r.m[row + 1] = a0 * b.m[3] + a1 * b.m[4] + a2 * b.m[5];
            r.m[row + 2] = a0 * b.m[6] + a1 * b.m[7] + a2 * b.m[8];
        }
        return r;
    }

    pub inline fn transAMul(a: Mat3, b: Mat3) Mat3 {
        var r: Mat3 = undefined;
        inline for (0..3) |i| {
            const a0 = a.m[0 * 3 + i];
            const a1 = a.m[1 * 3 + i];
            const a2 = a.m[2 * 3 + i];
            r.m[i * 3 + 0] = a0 * b.m[0] + a1 * b.m[3] + a2 * b.m[6];
            r.m[i * 3 + 1] = a0 * b.m[1] + a1 * b.m[4] + a2 * b.m[7];
            r.m[i * 3 + 2] = a0 * b.m[2] + a1 * b.m[5] + a2 * b.m[8];
        }
        return r;
    }

    pub inline fn det(a: Mat3) f64 {
        return a.m[0] * (a.m[4] * a.m[8] - a.m[5] * a.m[7]) -
            a.m[1] * (a.m[3] * a.m[8] - a.m[5] * a.m[6]) +
            a.m[2] * (a.m[3] * a.m[7] - a.m[4] * a.m[6]);
    }

    /// Cofactor matrix dJ/dF = det(F) * F^{-T} (always well-defined even when det(F) <= 0!)
    pub inline fn cofactor(a: Mat3) Mat3 {
        return .{ .m = .{
            a.m[4] * a.m[8] - a.m[5] * a.m[7],
            a.m[5] * a.m[6] - a.m[3] * a.m[8],
            a.m[3] * a.m[7] - a.m[4] * a.m[6],

            a.m[2] * a.m[7] - a.m[1] * a.m[8],
            a.m[0] * a.m[8] - a.m[2] * a.m[6],
            a.m[1] * a.m[6] - a.m[0] * a.m[7],

            a.m[1] * a.m[5] - a.m[2] * a.m[4],
            a.m[2] * a.m[3] - a.m[0] * a.m[5],
            a.m[0] * a.m[4] - a.m[1] * a.m[3],
        } };
    }

    pub inline fn inv(a: Mat3) Mat3 {
        const c = a.cofactor();
        const d = a.m[0] * c.m[0] + a.m[1] * c.m[1] + a.m[2] * c.m[2];
        const inv_d = 1.0 / d;
        // Inverse is cofactor^T / det
        return .{ .m = .{
            c.m[0] * inv_d, c.m[3] * inv_d, c.m[6] * inv_d,
            c.m[1] * inv_d, c.m[4] * inv_d, c.m[7] * inv_d,
            c.m[2] * inv_d, c.m[5] * inv_d, c.m[8] * inv_d,
        } };
    }

    pub inline fn frobNormSq(a: Mat3) f64 {
        var s: f64 = 0.0;
        inline for (0..9) |i| s += a.m[i] * a.m[i];
        return s;
    }

    pub inline fn doubleDot(a: Mat3, b: Mat3) f64 {
        var s: f64 = 0.0;
        inline for (0..9) |i| s += a.m[i] * b.m[i];
        return s;
    }
};

pub const SymEigen3 = struct {
    q: Mat3,
    evals: [3]f64,
};

/// Symmetric 3x3 Jacobi eigensolver: S = Q * diag(evals) * Q^T with sorted eigenvalues (descending) and det(Q)=+1.
pub fn symEigen3(sym_in: [6]f64) SymEigen3 {
    // sym_in = [s00, s11, s22, s01, s02, s12]
    var a = [9]f64{
        sym_in[0], sym_in[3], sym_in[4],
        sym_in[3], sym_in[1], sym_in[5],
        sym_in[4], sym_in[5], sym_in[2],
    };
    var q = Mat3.identity();

    const p_idx = [3]usize{ 0, 0, 1 };
    const q_idx = [3]usize{ 1, 2, 2 };

    for (0..8) |_| {
        const off = @abs(a[1]) + @abs(a[2]) + @abs(a[5]);
        if (off < 1e-15) break;

        for (0..3) |pair| {
            const p = p_idx[pair];
            const qi = q_idx[pair];
            const apq = a[p * 3 + qi];
            if (@abs(apq) < 1e-16) continue;

            const app = a[p * 3 + p];
            const aqq = a[qi * 3 + qi];
            const tau = (aqq - app) / (2.0 * apq);
            const t: f64 = if (tau >= 0.0)
                1.0 / (tau + @sqrt(1.0 + tau * tau))
            else
                -1.0 / (-tau + @sqrt(1.0 + tau * tau));
            const c = 1.0 / @sqrt(1.0 + t * t);
            const s = t * c;

            a[p * 3 + p] = app - t * apq;
            a[qi * 3 + qi] = aqq + t * apq;
            a[p * 3 + qi] = 0.0;
            a[qi * 3 + p] = 0.0;

            const r = 3 - p - qi;
            const arp = a[r * 3 + p];
            const arq = a[r * 3 + qi];
            const nrp = c * arp - s * arq;
            const nrq = s * arp + c * arq;
            a[r * 3 + p] = nrp;
            a[p * 3 + r] = nrp;
            a[r * 3 + qi] = nrq;
            a[qi * 3 + r] = nrq;

            inline for (0..3) |row| {
                const vp = q.m[row * 3 + p];
                const vq = q.m[row * 3 + qi];
                q.m[row * 3 + p] = c * vp - s * vq;
                q.m[row * 3 + qi] = s * vp + c * vq;
            }
        }
    }

    var evals = [3]f64{ a[0], a[4], a[8] };
    inline for (0..2) |i| {
        var best: usize = i;
        var j: usize = i + 1;
        while (j < 3) : (j += 1) {
            if (evals[j] > evals[best]) best = j;
        }
        if (best != i) {
            const tmp = evals[i];
            evals[i] = evals[best];
            evals[best] = tmp;
            inline for (0..3) |row| {
                const tv = q.m[row * 3 + i];
                q.m[row * 3 + i] = q.m[row * 3 + best];
                q.m[row * 3 + best] = tv;
            }
        }
    }

    if (q.det() < 0.0) {
        q.m[2] = -q.m[2];
        q.m[5] = -q.m[5];
        q.m[8] = -q.m[8];
    }

    return .{ .q = q, .evals = evals };
}

pub const SVD3 = struct {
    u: Mat3,
    sigma: [3]f64,
    v: Mat3,
};

fn normalizeOrFallback(v: Vec3, fallback: Vec3) Vec3 {
    const n2 = v.dot(v);
    if (n2 > 1e-24) {
        return v.scale(1.0 / @sqrt(n2));
    }
    return fallback;
}

/// Inversion-safe rotation-variant 3x3 SVD: F = U * diag(sigma) * V^T with det(U) = det(V) = +1.
/// When det(F) < 0, sigma[2] < 0 preserves the exact reflection.
pub fn computeSVD3(f: Mat3) SVD3 {
    const ftf = f.transAMul(f);
    const eig = symEigen3(.{
        ftf.m[0],
        ftf.m[4],
        ftf.m[8],
        0.5 * (ftf.m[1] + ftf.m[3]),
        0.5 * (ftf.m[2] + ftf.m[6]),
        0.5 * (ftf.m[5] + ftf.m[7]),
    });

    const v = eig.q;
    const b = f.mul(v);
    const b0 = Vec3.init(b.m[0], b.m[3], b.m[6]);
    const b1 = Vec3.init(b.m[1], b.m[4], b.m[7]);
    const b2 = Vec3.init(b.m[2], b.m[5], b.m[8]);

    const s0 = @sqrt(b0.dot(b0));
    const col_u0 = normalizeOrFallback(b0, Vec3.init(1, 0, 0));

    const b1_orth = b1.sub(col_u0.scale(col_u0.dot(b1)));
    const s1 = @sqrt(b1_orth.dot(b1_orth));
    const col_u1 = if (s1 > 1e-12)
        b1_orth.scale(1.0 / s1)
    else blk: {
        const cand = if (@abs(col_u0.x) < 0.9) Vec3.init(1, 0, 0) else Vec3.init(0, 1, 0);
        break :blk normalizeOrFallback(cand.sub(col_u0.scale(col_u0.dot(cand))), Vec3.init(0, 1, 0));
    };

    const col_u2 = col_u0.cross(col_u1);
    const s2 = b2.dot(col_u2);

    return .{
        .u = Mat3.fromCols(col_u0, col_u1, col_u2),
        .sigma = .{ s0, s1, s2 },
        .v = v,
    };
}

test "SVD preserves negative det(F) on inverted element" {
    const f = Mat3{ .m = .{
        1.1,  0.2,  -0.1,
        0.15, -0.7, 0.25,
        -0.2, 0.1,  0.9,
    } };
    const svd = computeSVD3(f);
    try std.testing.expect(svd.sigma[2] < 0.0);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), svd.u.det(), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), svd.v.det(), 1e-12);
    const us = Mat3{ .m = .{
        svd.u.m[0] * svd.sigma[0], svd.u.m[1] * svd.sigma[1], svd.u.m[2] * svd.sigma[2],
        svd.u.m[3] * svd.sigma[0], svd.u.m[4] * svd.sigma[1], svd.u.m[5] * svd.sigma[2],
        svd.u.m[6] * svd.sigma[0], svd.u.m[7] * svd.sigma[1], svd.u.m[8] * svd.sigma[2],
    } };
    const rec = us.mulTransB(svd.v);
    for (0..9) |i| {
        try std.testing.expectApproxEqAbs(f.m[i], rec.m[i], 1e-11);
    }
}
