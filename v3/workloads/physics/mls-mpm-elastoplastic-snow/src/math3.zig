const std = @import("std");

pub const Vec3 = struct {
    x: f32,
    y: f32,
    z: f32,

    pub inline fn init(x: f32, y: f32, z: f32) Vec3 {
        return .{ .x = x, .y = y, .z = z };
    }

    pub inline fn add(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x + b.x, .y = a.y + b.y, .z = a.z + b.z };
    }

    pub inline fn sub(a: Vec3, b: Vec3) Vec3 {
        return .{ .x = a.x - b.x, .y = a.y - b.y, .z = a.z - b.z };
    }

    pub inline fn scale(a: Vec3, s: f32) Vec3 {
        return .{ .x = a.x * s, .y = a.y * s, .z = a.z * s };
    }

    pub inline fn dot(a: Vec3, b: Vec3) f32 {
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

/// Row-major 3x3 f32 matrix
pub const Mat3 = struct {
    m: [9]f32,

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

    pub inline fn mulDiagTransB(u: Mat3, s: Vec3, v: Mat3) Mat3 {
        // Computes U * diag(s) * V^T
        const us = Mat3{ .m = .{
            u.m[0] * s.x, u.m[1] * s.y, u.m[2] * s.z,
            u.m[3] * s.x, u.m[4] * s.y, u.m[5] * s.z,
            u.m[6] * s.x, u.m[7] * s.y, u.m[8] * s.z,
        } };
        return us.mulTransB(v);
    }

    pub inline fn mulVec(a: Mat3, v: Vec3) Vec3 {
        return .{
            .x = a.m[0] * v.x + a.m[1] * v.y + a.m[2] * v.z,
            .y = a.m[3] * v.x + a.m[4] * v.y + a.m[5] * v.z,
            .z = a.m[6] * v.x + a.m[7] * v.y + a.m[8] * v.z,
        };
    }

    pub inline fn det(a: Mat3) f32 {
        return a.m[0] * (a.m[4] * a.m[8] - a.m[5] * a.m[7]) -
            a.m[1] * (a.m[3] * a.m[8] - a.m[5] * a.m[6]) +
            a.m[2] * (a.m[3] * a.m[7] - a.m[4] * a.m[6]);
    }
};

pub const SVD3 = struct {
    u: Mat3,
    sigma: Vec3,
    v: Mat3,
};

fn normalizeOrFallback(v: Vec3, fallback: Vec3) Vec3 {
    const n2 = v.dot(v);
    if (n2 > 1e-20) {
        return v.scale(1.0 / @sqrt(n2));
    }
    return fallback;
}

/// Fast 3x3 rotation-variant SVD using Jacobi diagonalization on F^T F.
/// Guarantees det(U) = det(V) = +1 and sigma.x >= sigma.y >= |sigma.z|.
pub fn computeSVD3(f: Mat3) SVD3 {
    const ftf = f.transAMul(f);
    var a = [9]f32{
        ftf.m[0],                      0.5 * (ftf.m[1] + ftf.m[3]), 0.5 * (ftf.m[2] + ftf.m[6]),
        0.5 * (ftf.m[1] + ftf.m[3]),   ftf.m[4],                    0.5 * (ftf.m[5] + ftf.m[7]),
        0.5 * (ftf.m[2] + ftf.m[6]),   0.5 * (ftf.m[5] + ftf.m[7]), ftf.m[8],
    };

    var v = Mat3.identity();
    const p_idx = [3]usize{ 0, 0, 1 };
    const q_idx = [3]usize{ 1, 2, 2 };

    // 5 Jacobi sweeps converge to full f32 precision on 3x3 symmetric matrices
    for (0..5) |_| {
        const off = @abs(a[1]) + @abs(a[2]) + @abs(a[5]);
        if (off < 1e-7) break;

        for (0..3) |pair| {
            const p = p_idx[pair];
            const q = q_idx[pair];
            const apq = a[p * 3 + q];
            if (@abs(apq) < 1e-12) continue;

            const app = a[p * 3 + p];
            const aqq = a[q * 3 + q];
            const tau = (aqq - app) / (2.0 * apq);
            const t: f32 = if (tau >= 0.0)
                1.0 / (tau + @sqrt(1.0 + tau * tau))
            else
                -1.0 / (-tau + @sqrt(1.0 + tau * tau));
            const c = 1.0 / @sqrt(1.0 + t * t);
            const s = t * c;

            a[p * 3 + p] = app - t * apq;
            a[q * 3 + q] = aqq + t * apq;
            a[p * 3 + q] = 0.0;
            a[q * 3 + p] = 0.0;

            const r = 3 - p - q;
            const arp = a[r * 3 + p];
            const arq = a[r * 3 + q];
            const nrp = c * arp - s * arq;
            const nrq = s * arp + c * arq;
            a[r * 3 + p] = nrp;
            a[p * 3 + r] = nrp;
            a[r * 3 + q] = nrq;
            a[q * 3 + r] = nrq;

            inline for (0..3) |row| {
                const vp = v.m[row * 3 + p];
                const vq = v.m[row * 3 + q];
                v.m[row * 3 + p] = c * vp - s * vq;
                v.m[row * 3 + q] = s * vp + c * vq;
            }
        }
    }

    var evals = [3]f32{ a[0], a[4], a[8] };
    // Sort descending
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
                const tv = v.m[row * 3 + i];
                v.m[row * 3 + i] = v.m[row * 3 + best];
                v.m[row * 3 + best] = tv;
            }
        }
    }

    if (v.det() < 0.0) {
        v.m[2] = -v.m[2];
        v.m[5] = -v.m[5];
        v.m[8] = -v.m[8];
    }

    const b = f.mul(v);
    const b0 = Vec3.init(b.m[0], b.m[3], b.m[6]);
    const b1 = Vec3.init(b.m[1], b.m[4], b.m[7]);
    const b2 = Vec3.init(b.m[2], b.m[5], b.m[8]);

    const s0 = @sqrt(b0.dot(b0));
    const col_u0 = normalizeOrFallback(b0, Vec3.init(1, 0, 0));

    const b1_orth = b1.sub(col_u0.scale(col_u0.dot(b1)));
    const s1 = @sqrt(b1_orth.dot(b1_orth));
    const col_u1 = if (s1 > 1e-7)
        b1_orth.scale(1.0 / s1)
    else blk: {
        const cand = if (@abs(col_u0.x) < 0.9) Vec3.init(1, 0, 0) else Vec3.init(0, 1, 0);
        break :blk normalizeOrFallback(cand.sub(col_u0.scale(col_u0.dot(cand))), Vec3.init(0, 1, 0));
    };

    const col_u2 = col_u0.cross(col_u1);
    const s2 = b2.dot(col_u2);

    return .{
        .u = Mat3.fromCols(col_u0, col_u1, col_u2),
        .sigma = Vec3.init(s0, s1, s2),
        .v = v,
    };
}

test "3x3 SVD reconstructs F accurately" {
    const f = Mat3{ .m = .{
        1.25, -0.35, 0.18,
        0.42, 0.88,  -0.27,
        -0.15, 0.31, 1.12,
    } };
    const svd = computeSVD3(f);
    const rec = Mat3.mulDiagTransB(svd.u, svd.sigma, svd.v);
    for (0..9) |i| {
        try std.testing.expectApproxEqAbs(f.m[i], rec.m[i], 1e-4);
    }
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), svd.u.det(), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), svd.v.det(), 1e-4);
}
