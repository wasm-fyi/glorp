const std = @import("std");
const mat3 = @import("mat3.zig");
const mesh_mod = @import("mesh.zig");

const Vec3 = mat3.Vec3;
const Mat3 = mat3.Mat3;
const TetMesh = mesh_mod.TetMesh;
const TetElement = mesh_mod.TetElement;

/// Cached SPD-projected principal Hessian for one tetrahedron (Smith et al. 2018 Stable Neo-Hookean).
pub const ElementHessian = struct {
    u: Mat3,
    v: Mat3,
    scale_h: [9]f64, // Clamped SPD 3x3 diagonal scaling block A_scale^+
    lam_flip: [3]f64, // Clamped SPD flip eigenvalues for pairs (1,2), (2,0), (0,1) indexed by complementary axis k=0,1,2
    lam_twist: [3]f64, // Clamped SPD twist eigenvalues for pairs (1,2), (2,0), (0,1) indexed by complementary axis k=0,1,2
};

pub const EnergyStats = struct {
    elastic_energy: f64,
    min_j: f64,
    max_j: f64,
    inverted_count: u32,
};

pub inline fn computeF(tet: *const TetElement, x: []const f64) Mat3 {
    const b0 = @as(usize, tet.n[0]) * 3;
    const b1 = @as(usize, tet.n[1]) * 3;
    const b2 = @as(usize, tet.n[2]) * 3;
    const b3 = @as(usize, tet.n[3]) * 3;

    const p0 = Vec3.init(x[b0], x[b0 + 1], x[b0 + 2]);
    const d1 = Vec3.init(x[b1] - p0.x, x[b1 + 1] - p0.y, x[b1 + 2] - p0.z);
    const d2 = Vec3.init(x[b2] - p0.x, x[b2 + 1] - p0.y, x[b2 + 2] - p0.z);
    const d3 = Vec3.init(x[b3] - p0.x, x[b3 + 1] - p0.y, x[b3 + 2] - p0.z);

    return Mat3.fromCols(d1, d2, d3).mul(tet.dm_inv);
}

/// Stable Neo-Hookean energy density (Smith et al. 2018):
///   Psi(F) = (mu/2)*(||F||_F^2 - 3) + (lambda/2)*(J - alpha)^2 - mu^2/(2*lambda)
/// where alpha = 1 + mu/lambda. Smooth and coercive for ALL J in (-inf, +inf) including J <= 0!
pub inline fn energyDensity(f: Mat3, mu: f64, lam: f64) f64 {
    const ic = f.frobNormSq();
    const j = f.det();
    const jm1 = j - 1.0;
    return 0.5 * mu * (ic - 3.0) - mu * jm1 + 0.5 * lam * jm1 * jm1;
}

/// First Piola-Kirchhoff stress tensor: P(F) = mu * F + (lambda * (J - 1) - mu) * cof(F)
pub inline fn pk1Stress(f: Mat3, mu: f64, lam: f64) Mat3 {
    const j = f.det();
    const cof = f.cofactor();
    const c_scale = lam * (j - 1.0) - mu;

    var p: Mat3 = undefined;
    inline for (0..9) |k| {
        p.m[k] = mu * f.m[k] + c_scale * cof.m[k];
    }
    return p;
}

/// Build SPD-projected principal Hessian for element deformation gradient F.
pub fn buildElementHessian(f: Mat3, mu: f64, lam: f64) ElementHessian {
    const svd = mat3.computeSVD3(f);
    const s0 = svd.sigma[0];
    const s1 = svd.sigma[1];
    const s2 = svd.sigma[2];
    const j = s0 * s1 * s2;

    // 3x3 scaling Hessian block in principal stretches (division-free!)
    const c0 = s1 * s2;
    const c1 = s0 * s2;
    const c2 = s0 * s1;
    const a00 = mu + lam * c0 * c0;
    const a11 = mu + lam * c1 * c1;
    const a22 = mu + lam * c2 * c2;
    const off_coeff = lam * (2.0 * j - 1.0) - mu;
    const a01 = off_coeff * s2;
    const a02 = off_coeff * s1;
    const a12 = off_coeff * s0;

    // Eigen-project 3x3 scaling block to guarantee strict SPD
    const eig = mat3.symEigen3(.{ a00, a11, a22, a01, a02, a12 });
    const eps_clamp: f64 = 1e-6;
    const e0 = @max(eig.evals[0], eps_clamp);
    const e1 = @max(eig.evals[1], eps_clamp);
    const e2 = @max(eig.evals[2], eps_clamp);

    const q = eig.q;
    var scale_h: [9]f64 = undefined;
    inline for (0..3) |r| {
        inline for (0..3) |c| {
            scale_h[r * 3 + c] =
                q.m[r * 3 + 0] * e0 * q.m[c * 3 + 0] +
                q.m[r * 3 + 1] * e1 * q.m[c * 3 + 1] +
                q.m[r * 3 + 2] * e2 * q.m[c * 3 + 2];
        }
    }

    // Analytic flip and twist eigenvalues indexed by complementary singular value s_k
    const ja_lam = lam * (j - 1.0) - mu;
    const sigmas = [3]f64{ s0, s1, s2 };
    var lam_flip: [3]f64 = undefined;
    var lam_twist: [3]f64 = undefined;
    inline for (0..3) |k| {
        lam_flip[k] = @max(mu - ja_lam * sigmas[k], eps_clamp);
        lam_twist[k] = @max(mu + ja_lam * sigmas[k], eps_clamp);
    }

    return .{
        .u = svd.u,
        .v = svd.v,
        .scale_h = scale_h,
        .lam_flip = lam_flip,
        .lam_twist = lam_twist,
    };
}

/// Apply SPD-projected element Hessian to dF: returns dP = H^+(F) : dF.
pub inline fn applyElementHessian(h: *const ElementHessian, df: Mat3) Mat3 {
    // Rotate to principal basis: M = U^T * dF * V
    const m = h.u.transAMul(df).mul(h.v);

    // Apply clamped 3x3 scaling Hessian to diagonal of M
    const d0 = m.m[0];
    const d1 = m.m[4];
    const d2 = m.m[8];

    var out_m: Mat3 = undefined;
    out_m.m[0] = h.scale_h[0] * d0 + h.scale_h[1] * d1 + h.scale_h[2] * d2;
    out_m.m[4] = h.scale_h[3] * d0 + h.scale_h[4] * d1 + h.scale_h[5] * d2;
    out_m.m[8] = h.scale_h[6] * d0 + h.scale_h[7] * d1 + h.scale_h[8] * d2;

    // Pair (0,1) -> complementary axis k = 2
    {
        const s = 0.5 * (m.m[1] + m.m[3]);
        const a = 0.5 * (m.m[1] - m.m[3]);
        out_m.m[1] = h.lam_flip[2] * s + h.lam_twist[2] * a;
        out_m.m[3] = h.lam_flip[2] * s - h.lam_twist[2] * a;
    }
    // Pair (0,2) -> complementary axis k = 1
    {
        const s = 0.5 * (m.m[2] + m.m[6]);
        const a = 0.5 * (m.m[2] - m.m[6]);
        out_m.m[2] = h.lam_flip[1] * s + h.lam_twist[1] * a;
        out_m.m[6] = h.lam_flip[1] * s - h.lam_twist[1] * a;
    }
    // Pair (1,2) -> complementary axis k = 0
    {
        const s = 0.5 * (m.m[5] + m.m[7]);
        const a = 0.5 * (m.m[5] - m.m[7]);
        out_m.m[5] = h.lam_flip[0] * s + h.lam_twist[0] * a;
        out_m.m[7] = h.lam_flip[0] * s - h.lam_twist[0] * a;
    }

    // Rotate back: dP = U * out_m * V^T
    return h.u.mul(out_m).mulTransB(h.v);
}

/// Evaluate total Stable Neo-Hookean elastic energy and optionally assemble forces & SPD Hessians.
pub fn evaluateMesh(
    m: *const TetMesh,
    x: []const f64,
    f_int_opt: ?[]f64,
    hessians_opt: ?[]ElementHessian,
) EnergyStats {
    if (f_int_opt) |f_int| {
        @memset(f_int, 0.0);
    }

    var total_energy: f64 = 0.0;
    var min_j: f64 = 1e30;
    var max_j: f64 = -1e30;
    var inverted: u32 = 0;

    for (m.tets[0..m.num_tets], 0..) |*tet, e| {
        const f = computeF(tet, x);
        const j = f.det();
        if (j < min_j) min_j = j;
        if (j > max_j) max_j = j;
        if (j <= 0.0) inverted += 1;

        total_energy += tet.rest_vol * energyDensity(f, tet.mu, tet.lambda);

        if (f_int_opt) |f_int| {
            const p = pk1Stress(f, tet.mu, tet.lambda);
            const h_mat = p.mulTransB(tet.dm_inv);
            const scale = -tet.rest_vol;

            const b0 = @as(usize, tet.n[0]) * 3;
            const b1 = @as(usize, tet.n[1]) * 3;
            const b2 = @as(usize, tet.n[2]) * 3;
            const b3 = @as(usize, tet.n[3]) * 3;

            const f1x = scale * h_mat.m[0];
            const f1y = scale * h_mat.m[3];
            const f1z = scale * h_mat.m[6];
            const f2x = scale * h_mat.m[1];
            const f2y = scale * h_mat.m[4];
            const f2z = scale * h_mat.m[7];
            const f3x = scale * h_mat.m[2];
            const f3y = scale * h_mat.m[5];
            const f3z = scale * h_mat.m[8];

            f_int[b1 + 0] += f1x;
            f_int[b1 + 1] += f1y;
            f_int[b1 + 2] += f1z;
            f_int[b2 + 0] += f2x;
            f_int[b2 + 1] += f2y;
            f_int[b2 + 2] += f2z;
            f_int[b3 + 0] += f3x;
            f_int[b3 + 1] += f3y;
            f_int[b3 + 2] += f3z;

            f_int[b0 + 0] -= (f1x + f2x + f3x);
            f_int[b0 + 1] -= (f1y + f2y + f3y);
            f_int[b0 + 2] -= (f1z + f2z + f3z);
        }

        if (hessians_opt) |hessians| {
            hessians[e] = buildElementHessian(f, tet.mu, tet.lambda);
        }
    }

    return .{
        .elastic_energy = total_energy,
        .min_j = min_j,
        .max_j = max_j,
        .inverted_count = inverted,
    };
}

/// Matrix-free SPD Hessian-vector product: out += coeff * H^+(x) * p
pub fn addHessianMatVec(
    m: *const TetMesh,
    hessians: []const ElementHessian,
    p: []const f64,
    coeff: f64,
    out: []f64,
) void {
    for (m.tets[0..m.num_tets], 0..) |*tet, e| {
        const df = computeF(tet, p);
        const dp = applyElementHessian(&hessians[e], df);
        const dh = dp.mulTransB(tet.dm_inv);
        const scale = coeff * tet.rest_vol;

        const b0 = @as(usize, tet.n[0]) * 3;
        const b1 = @as(usize, tet.n[1]) * 3;
        const b2 = @as(usize, tet.n[2]) * 3;
        const b3 = @as(usize, tet.n[3]) * 3;

        const k1x = scale * dh.m[0];
        const k1y = scale * dh.m[3];
        const k1z = scale * dh.m[6];
        const k2x = scale * dh.m[1];
        const k2y = scale * dh.m[4];
        const k2z = scale * dh.m[7];
        const k3x = scale * dh.m[2];
        const k3y = scale * dh.m[5];
        const k3z = scale * dh.m[8];

        out[b1 + 0] += k1x;
        out[b1 + 1] += k1y;
        out[b1 + 2] += k1z;
        out[b2 + 0] += k2x;
        out[b2 + 1] += k2y;
        out[b2 + 2] += k2z;
        out[b3 + 0] += k3x;
        out[b3 + 1] += k3y;
        out[b3 + 2] += k3z;

        out[b0 + 0] -= (k1x + k2x + k3x);
        out[b0 + 1] -= (k1y + k2y + k3y);
        out[b0 + 2] -= (k1z + k2z + k3z);
    }
}

/// Assemble exact Jacobi diagonal of coeff * H^+(x) by evaluating element action on nodal basis gradients.
pub fn assembleHessianDiag(
    m: *const TetMesh,
    hessians: []const ElementHessian,
    coeff: f64,
    diag: []f64,
) void {
    for (m.tets[0..m.num_tets], 0..) |*tet, e| {
        const h = &hessians[e];
        const dm = tet.dm_inv;

        // Shape gradients g_a for nodes 0..3
        const g1 = Vec3.init(dm.m[0], dm.m[1], dm.m[2]);
        const g2 = Vec3.init(dm.m[3], dm.m[4], dm.m[5]);
        const g3 = Vec3.init(dm.m[6], dm.m[7], dm.m[8]);
        const g0 = Vec3.init(-(g1.x + g2.x + g3.x), -(g1.y + g2.y + g3.y), -(g1.z + g2.z + g3.z));
        const grads = [4]Vec3{ g0, g1, g2, g3 };
        const scale = coeff * tet.rest_vol;

        inline for (0..4) |a| {
            const base = @as(usize, tet.n[a]) * 3;
            const g = grads[a];
            inline for (0..3) |d| {
                // Unit displacement along axis d for node a produces dF = e_d * g^T
                var df = Mat3.zero();
                df.m[d * 3 + 0] = g.x;
                df.m[d * 3 + 1] = g.y;
                df.m[d * 3 + 2] = g.z;
                const dp = applyElementHessian(h, df);
                // Diagonal entry is V_e * (dP : dF)
                const entry = dp.m[d * 3 + 0] * g.x + dp.m[d * 3 + 1] * g.y + dp.m[d * 3 + 2] * g.z;
                diag[base + d] += scale * entry;
            }
        }
    }
}

test "Stable Neo-Hookean PK1 and Hessian match finite differences even on inverted F" {
    const mu: f64 = 1.5e4;
    const lam: f64 = 4.5e4;

    // Test 1: Rest pose F = I is strictly stress-free
    const p_rest = pk1Stress(Mat3.identity(), mu, lam);
    for (0..9) |i| {
        try std.testing.expectApproxEqAbs(@as(f64, 0.0), p_rest.m[i], 1e-12);
    }

    // Test 2: Inverted deformation gradient det(F) < 0 matches finite-difference PK1
    const f_inv = Mat3{ .m = .{
        1.15,  0.18, -0.09,
        0.12, -0.55,  0.22,
        -0.14, 0.08,  0.95,
    } };
    try std.testing.expect(f_inv.det() < 0.0);

    const df = Mat3{ .m = .{
        0.3, -0.2, 0.1,
        0.4,  0.5, -0.3,
        -0.1, 0.2, 0.6,
    } };
    const eps: f64 = 1e-7;
    var f_plus = f_inv;
    var f_minus = f_inv;
    for (0..9) |i| {
        f_plus.m[i] += eps * df.m[i];
        f_minus.m[i] -= eps * df.m[i];
    }
    const fd_dpsi = (energyDensity(f_plus, mu, lam) - energyDensity(f_minus, mu, lam)) / (2.0 * eps);
    const analytic_dpsi = pk1Stress(f_inv, mu, lam).doubleDot(df);
    try std.testing.expectApproxEqRel(fd_dpsi, analytic_dpsi, 1e-7);

    // Test 3: SPD-projected Hessian is strictly positive definite (dF : H^+ : dF > 0) even on inverted F!
    const h = buildElementHessian(f_inv, mu, lam);
    const dp = applyElementHessian(&h, df);
    try std.testing.expect(dp.doubleDot(df) > 0.0);

    // Test 4: On a deformed non-inverted F where all exact eigenvalues are positive (J < alpha),
    // H^+ is unprojected and matches finite-difference dP to 1e-6!
    const f_stretch = Mat3{ .m = .{
        1.08, 0.04, -0.02,
        0.03, 1.05,  0.03,
        -0.02, 0.02, 1.04,
    } };
    var fs_plus = f_stretch;
    var fs_minus = f_stretch;
    for (0..9) |i| {
        fs_plus.m[i] += eps * df.m[i];
        fs_minus.m[i] -= eps * df.m[i];
    }
    const p_plus = pk1Stress(fs_plus, mu, lam);
    const p_minus = pk1Stress(fs_minus, mu, lam);
    const h_s = buildElementHessian(f_stretch, mu, lam);
    const dp_s = applyElementHessian(&h_s, df);
    for (0..9) |i| {
        const fd_dp = (p_plus.m[i] - p_minus.m[i]) / (2.0 * eps);
        try std.testing.expectApproxEqRel(fd_dp, dp_s.m[i], 1e-6);
    }
}
