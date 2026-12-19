const std = @import("std");
const math3 = @import("math3.zig");

const Vec3 = math3.Vec3;
const Mat3 = math3.Mat3;

pub const MaterialKind = enum(u8) {
    snow = 0,
    sand_mud = 1,
    elastic_solid = 2,
};

pub const StressResult = struct {
    kirchhoff: Mat3, // tau = P * F^T
    f_new: Mat3,     // Plasticity-projected deformation gradient F_e
    jp_new: f32,     // Updated hardening / damage scalar
};

/// Evaluate elastoplastic constitutive model and return Kirchhoff stress tau = P F^T.
pub fn evaluateStress(mat: MaterialKind, f_in: Mat3, jp_in: f32) StressResult {
    return switch (mat) {
        .snow => evalSnow(f_in, jp_in),
        .sand_mud => evalDruckerPragerMud(f_in, jp_in),
        .elastic_solid => evalFracturingElastic(f_in, jp_in),
    };
}

/// Stomakhin et al. (2013) Snow Constitutive Model:
/// Singular-value plastic clamping [1 - theta_c, 1 + theta_s] + exponential hardening exp(xi * (1 - Jp))
/// + Fixed Corotated hyperelasticity.
fn evalSnow(f_in: Mat3, jp_in: f32) StressResult {
    const svd = math3.computeSVD3(f_in);

    const theta_c: f32 = 2.5e-2;
    const theta_s: f32 = 7.5e-3;
    const min_s: f32 = 1.0 - theta_c;
    const max_s: f32 = 1.0 + theta_s;

    const old_j = svd.sigma.x * svd.sigma.y * svd.sigma.z;
    const s0 = std.math.clamp(svd.sigma.x, min_s, max_s);
    const s1 = std.math.clamp(svd.sigma.y, min_s, max_s);
    const s2 = std.math.clamp(svd.sigma.z, min_s, max_s);
    const new_j = s0 * s1 * s2;

    const clamped_sigma = Vec3.init(s0, s1, s2);
    const f_e = Mat3.mulDiagTransB(svd.u, clamped_sigma, svd.v);

    // Update plastic determinant J_p
    const ratio = if (@abs(new_j) > 1e-6) old_j / new_j else 1.0;
    const jp_new = std.math.clamp(jp_in * ratio, 0.1, 20.0);

    // Exponential hardening (xi = 10.0)
    const xi: f32 = 10.0;
    const hardening = std.math.clamp(@exp(std.math.clamp(xi * (1.0 - jp_new), -6.0, 6.0)), 0.1, 100.0);

    const youngs_0: f32 = 1.4e5;
    const nu: f32 = 0.2;
    const mu_0 = youngs_0 / (2.0 * (1.0 + nu));
    const lam_0 = (youngs_0 * nu) / ((1.0 + nu) * (1.0 - 2.0 * nu));
    const mu = mu_0 * hardening;
    const lam = lam_0 * hardening;

    // Polar rotation R = U * V^T
    const r = svd.u.mulTransB(svd.v);

    // Fixed Corotated Kirchhoff stress: tau = 2*mu*(F_e - R)*F_e^T + lam*(J_e - 1)*J_e*I
    var f_minus_r: Mat3 = undefined;
    inline for (0..9) |i| {
        f_minus_r.m[i] = f_e.m[i] - r.m[i];
    }
    var tau = f_minus_r.mulTransB(f_e);
    const two_mu = 2.0 * mu;
    inline for (0..9) |i| {
        tau.m[i] *= two_mu;
    }
    const vol_term = lam * (new_j - 1.0) * new_j;
    tau.m[0] += vol_term;
    tau.m[4] += vol_term;
    tau.m[8] += vol_term;

    return .{
        .kirchhoff = tau,
        .f_new = f_e,
        .jp_new = jp_new,
    };
}

/// Klár et al. (2016) Drucker-Prager Elastoplastic Wet Mud / Sand:
/// Hencky logarithmic strain projected onto cohesive Drucker-Prager yield cone.
fn evalDruckerPragerMud(f_in: Mat3, jp_in: f32) StressResult {
    const svd = math3.computeSVD3(f_in);

    // Clamp singular values strictly positive for Hencky logarithm
    const s0 = std.math.clamp(svd.sigma.x, 0.2, 5.0);
    const s1 = std.math.clamp(svd.sigma.y, 0.2, 5.0);
    const s2 = std.math.clamp(svd.sigma.z, 0.2, 5.0);

    var e0 = @log(s0);
    var e1 = @log(s1);
    var e2 = @log(s2);

    const youngs: f32 = 8.0e4;
    const nu: f32 = 0.28;
    const mu = youngs / (2.0 * (1.0 + nu));
    const lam = (youngs * nu) / ((1.0 + nu) * (1.0 - 2.0 * nu));

    // Drucker-Prager cone parameters (friction angle ~30 deg + wet mud cohesion)
    const alpha: f32 = 0.3266;
    const cohesion: f32 = 0.012;

    const tr_e = e0 + e1 + e2;
    const mean_e = tr_e / 3.0;
    const dev0 = e0 - mean_e;
    const dev1 = e1 - mean_e;
    const dev2 = e2 - mean_e;
    const dev_norm = @sqrt(dev0 * dev0 + dev1 * dev1 + dev2 * dev2);

    var jp_new = jp_in;
    if (tr_e > cohesion) {
        // Case 1: tension beyond cohesive apex -> project to apex
        const apex = cohesion / 3.0;
        e0 = apex;
        e1 = apex;
        e2 = apex;
        jp_new = std.math.clamp(jp_in + (tr_e - cohesion), 0.5, 5.0);
    } else if (dev_norm > 1e-6) {
        // Yield function: delta_gamma = ||dev|| + (3*lam + 2*mu)/(2*mu) * alpha * (tr_e - cohesion)
        const kappa = (3.0 * lam + 2.0 * mu) / (2.0 * mu);
        const dg = dev_norm + kappa * alpha * (tr_e - cohesion);
        if (dg > 0.0) {
            // Case 3: shear yield -> return map onto Drucker-Prager cone
            const scale = (dev_norm - dg) / dev_norm;
            const clamp_s = @max(scale, 0.0);
            e0 = mean_e + dev0 * clamp_s;
            e1 = mean_e + dev1 * clamp_s;
            e2 = mean_e + dev2 * clamp_s;
            jp_new = std.math.clamp(jp_in + 0.1 * dg, 0.5, 5.0);
        }
    }

    const p_sigma = Vec3.init(@exp(e0), @exp(e1), @exp(e2));
    const f_e = Mat3.mulDiagTransB(svd.u, p_sigma, svd.v);

    // Kirchhoff stress in principal Hencky basis: tau = U * diag(2*mu*e + lam*tr(e)) * U^T
    const tr_p = e0 + e1 + e2;
    const diag_tau = Vec3.init(
        2.0 * mu * e0 + lam * tr_p,
        2.0 * mu * e1 + lam * tr_p,
        2.0 * mu * e2 + lam * tr_p,
    );
    const tau = Mat3.mulDiagTransB(svd.u, diag_tau, svd.u);

    return .{
        .kirchhoff = tau,
        .f_new = f_e,
        .jp_new = jp_new,
    };
}

/// Damage-softening fracturing elastic continuum solid (Fixed Corotated + tensile damage variable in jp).
fn evalFracturingElastic(f_in: Mat3, jp_in: f32) StressResult {
    const svd = math3.computeSVD3(f_in);
    const max_stretch = @max(svd.sigma.x, @max(svd.sigma.y, svd.sigma.z));

    // Accumulate irreversible tensile fracture damage when stretch > 1.12
    var integrity = jp_in; // 1.0 intact -> 0.08 fractured
    if (max_stretch > 1.12) {
        const excess = max_stretch - 1.12;
        integrity = @max(0.08, integrity - 1.8 * excess);
    }

    const youngs: f32 = 2.0e5 * integrity;
    const nu: f32 = 0.30;
    const mu = youngs / (2.0 * (1.0 + nu));
    const lam = (youngs * nu) / ((1.0 + nu) * (1.0 - 2.0 * nu));

    const r = svd.u.mulTransB(svd.v);
    const j = svd.sigma.x * svd.sigma.y * svd.sigma.z;

    var f_minus_r: Mat3 = undefined;
    inline for (0..9) |i| {
        f_minus_r.m[i] = f_in.m[i] - r.m[i];
    }
    var tau = f_minus_r.mulTransB(f_in);
    const two_mu = 2.0 * mu;
    inline for (0..9) |i| {
        tau.m[i] *= two_mu;
    }
    const vol_term = lam * (j - 1.0) * j;
    tau.m[0] += vol_term;
    tau.m[4] += vol_term;
    tau.m[8] += vol_term;

    return .{
        .kirchhoff = tau,
        .f_new = f_in,
        .jp_new = integrity,
    };
}
