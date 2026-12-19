const std = @import("std");
const m = @import("math3d.zig");
const fr = @import("fresnel.zig");

const Vec3 = m.Vec3;
const Rng = m.Rng;
const MicrofacetMaterial = fr.MicrofacetMaterial;

/// Smith GGX Lambda(w) for anisotropic roughness (alpha_x, alpha_y)
pub inline fn smithLambdaGGX(w: Vec3, alpha_x: f32, alpha_y: f32) f32 {
    if (w.z > 0.99999) return 0.0;
    if (w.z < -0.99999) return 0.0;
    const inv_z2 = 1.0 / @max(w.z * w.z, 1e-10);
    const alpha2 = alpha_x * alpha_x * w.x * w.x + alpha_y * alpha_y * w.y * w.y;
    const tan2_alpha2 = alpha2 * inv_z2;
    return 0.5 * (-1.0 + @sqrt(1.0 + tan2_alpha2));
}

/// Smith masking G1(w)
pub inline fn smithG1(w: Vec3, alpha_x: f32, alpha_y: f32) f32 {
    if (w.z <= 0.0) return 0.0;
    return 1.0 / (1.0 + smithLambdaGGX(w, alpha_x, alpha_y));
}

/// Height-dependent masking G1(w, h) = C1(h)^Lambda(w) for Gaussian height distribution
pub inline fn smithG1Height(w: Vec3, h: f32, alpha_x: f32, alpha_y: f32) f32 {
    if (w.z <= 0.0) return 0.0;
    const c1 = std.math.clamp(0.5 + 0.5 * m.erf(h * (1.0 / m.SQRT_2)), 0.0, 1.0);
    if (c1 <= 0.0) return 0.0;
    const lam = smithLambdaGGX(w, alpha_x, alpha_y);
    return std.math.pow(f32, c1, lam);
}

/// Gaussian height CDF C1(h)
pub inline fn heightCDF(h: f32) f32 {
    return std.math.clamp(0.5 + 0.5 * m.erf(h * (1.0 / m.SQRT_2)), 1e-6, 0.999999);
}

/// Inverse Gaussian height CDF invC1(U)
pub inline fn invHeightCDF(u: f32) f32 {
    return m.SQRT_2 * m.erfinv(2.0 * std.math.clamp(u, 1e-6, 0.999999) - 1.0);
}

/// Projected area of microsurface in direction w: A(w) = cos(theta) * (1 + Lambda(w))
pub inline fn projectedArea(w: Vec3, alpha_x: f32, alpha_y: f32) f32 {
    const cz = @abs(w.z);
    if (cz > 0.9999) return cz;
    const ax2 = alpha_x * alpha_x;
    const ay2 = alpha_y * alpha_y;
    const proj = @sqrt(w.x * w.x * ax2 + w.y * w.y * ay2 + w.z * w.z);
    return 0.5 * (cz + proj);
}

/// GGX NDF D(wm)
pub inline fn ggxD(wm: Vec3, alpha_x: f32, alpha_y: f32) f32 {
    if (wm.z <= 1e-6) return 0.0;
    const ex = wm.x / alpha_x;
    const ey = wm.y / alpha_y;
    const tmp = ex * ex + ey * ey + wm.z * wm.z;
    return 1.0 / (m.PI * alpha_x * alpha_y * tmp * tmp);
}

/// Heitz / Dupuy-Benyoub exact VNDF sampling (stretched ellipsoid -> spherical cap)
pub fn sampleGGXVNDF(w_in: Vec3, alpha_x: f32, alpha_y: f32, rand_u: f32, rand_v: f32) Vec3 {
    const w = if (w_in.z < 0.0) w_in.neg() else w_in;
    // Stretch view direction
    const v = Vec3.init(alpha_x * w.x, alpha_y * w.y, w.z).normalize();
    // Sample spherical cap in stretched space
    const phi = 2.0 * m.PI * rand_u;
    const z = (1.0 - rand_v) * (1.0 + v.z) - v.z;
    const sin_theta = @sqrt(@max(0.0, 1.0 - z * z));
    const x = sin_theta * @cos(phi);
    const y = sin_theta * @sin(phi);
    const c = Vec3.init(x, y, z);
    const h_stretched = c.add(v);
    // Unstretch back to microsurface normal
    return Vec3.init(alpha_x * h_stretched.x, alpha_y * h_stretched.y, @max(1e-6, h_stretched.z)).normalize();
}

/// Advance height along direction wr using Heitz (2016) height-field stochastic step.
/// Returns .{ escaped: bool, next_h: f32 }.
pub fn sampleNextHeight(wr: Vec3, h: f32, alpha_x: f32, alpha_y: f32, u: f32) struct { escaped: bool, h: f32 } {
    if (wr.z >= 0.99999) return .{ .escaped = true, .h = 10.0 };
    if (wr.z <= -0.99999) return .{ .escaped = false, .h = -10.0 };

    const c1 = heightCDF(h);
    const lam = smithLambdaGGX(wr, alpha_x, alpha_y);

    if (wr.z > 0.0) {
        // Leaving probability from height h along upward direction wr: G1(wr, h) = C1(h)^Lambda(wr)
        const g1h = std.math.pow(f32, c1, lam);
        if (u < g1h) {
            return .{ .escaped = true, .h = 10.0 };
        }
        // Conditional height distribution for intersection above h
        const ratio = std.math.clamp(u / @max(g1h, 1e-6), 1.0, 1e6);
        // Wait: Heitz Eq (10): C1(h_next) = C1(h) * (1 - u)^(-1/lam) when u is uniform in [0, 1 - g1h]?
        // Exact inversion of P(escape or hit <= h'):
        // C1(h')^(-lam) = C1(h)^(-lam) - ln(...) -> actually for uncorrelated Smith height-field:
        // Survival probability from h to h' (h' > h) is (C1(h) / C1(h'))^lam.
        // Thus we draw u in [0, 1]: if u < (C1(h))^lam (since C1(+inf)=1), ray escapes!
        // Otherwise survival = u => (C1(h) / C1(h'))^lam = u => C1(h') = C1(h) / u^(1/lam).
        _ = ratio;
        const inv_lam = 1.0 / @max(lam, 1e-6);
        const c1_next = std.math.clamp(c1 / std.math.pow(f32, @max(u, 1e-6), inv_lam), c1, 0.999999);
        return .{ .escaped = false, .h = invHeightCDF(c1_next) };
    } else {
        // Ray going downward (wr.z < 0): survival from h down to h' is (C1(h') / C1(h))^lam
        // Draw u in (0, 1]: C1(h') = C1(h) * u^(1/lam)
        const inv_lam = 1.0 / @max(lam, 1e-6);
        const c1_next = std.math.clamp(c1 * std.math.pow(f32, @max(u, 1e-6), inv_lam), 1e-6, c1);
        return .{ .escaped = false, .h = invHeightCDF(c1_next) };
    }
}

pub const WalkResult = struct {
    throughput: Vec3,
    wo: Vec3,
    bounces: u32,
    escaped_top: bool,
};

/// Run one unbiased Heitz (2016) height-field multi-scattering random walk inside the micro-cavity.
/// Used both for BRDF sampling and directional albedo / white-furnace integration.
pub fn sampleHeitzWalk(wi_in: Vec3, mat: MicrofacetMaterial, rng: *Rng, max_bounces: u32) WalkResult {
    var wr = wi_in.neg(); // Propagation direction entering microsurface (downward if wi.z > 0)
    var h: f32 = 10.0; // Start above surface
    var beta = Vec3.splat(1.0);
    var bounces: u32 = 0;

    // Initial intersection height from h = +inf along incoming ray wr = -wi
    const step0 = sampleNextHeight(wr, h, mat.alpha_x, mat.alpha_y, rng.nextF32Open());
    if (step0.escaped) {
        return .{ .throughput = beta, .wo = wi_in, .bounces = 0, .escaped_top = true };
    }
    h = step0.h;

    var outside = true;
    while (bounces < max_bounces) : (bounces += 1) {
        // Sample visible microfacet normal for current direction (-wr)
        const view = wr.neg();
        var wm = sampleGGXVNDF(view, mat.alpha_x, mat.alpha_y, rng.nextF32Open(), rng.nextF32Open());
        if (wm.dot(view) < 0.0) wm = wm.neg();

        const cos_i = view.dot(wm);
        switch (mat.kind) {
            .perfect_mirror => {
                // Reflect off microfacet normal
                wr = wr.sub(wm.scale(2.0 * wr.dot(wm))).normalize();
            },
            .conductor => {
                const f = fr.fresnelConductorRgb(cos_i, mat.eta, mat.k);
                beta = beta.mul(f);
                wr = wr.sub(wm.scale(2.0 * wr.dot(wm))).normalize();
            },
            .dielectric => {
                const eta_i: f32 = if (outside) 1.0 else mat.eta.y;
                const eta_t: f32 = if (outside) mat.eta.y else 1.0;
                const fres = fr.fresnelDielectric(cos_i, eta_i, eta_t);
                if (!fres.refracted or rng.nextF32Open() < fres.f) {
                    // Reflect
                    wr = wr.sub(wm.scale(2.0 * wr.dot(wm))).normalize();
                } else {
                    // Refract into/out of dielectric cavity
                    const n_oriented = if (outside) wm else wm.neg();
                    const c = view.dot(n_oriented);
                    wr = n_oriented.scale(fres.eta * c - fres.cos_t).sub(view.scale(fres.eta)).normalize();
                    outside = !outside;
                }
            },
        }

        // Advance height along new direction wr (for inside dielectric, flip vertical sense)
        const dir_for_height = if (outside) wr else wr.neg();
        const step = sampleNextHeight(dir_for_height, if (outside) h else -h, mat.alpha_x, mat.alpha_y, rng.nextF32Open());
        if (step.escaped) {
            return .{
                .throughput = beta,
                .wo = wr,
                .bounces = bounces + 1,
                .escaped_top = outside and wr.z > 0.0,
            };
        }
        h = if (outside) step.h else -step.h;

        // Russian roulette termination after bounce 6 to keep walk unbiased & bounded
        if (bounces >= 6) {
            const q = @max(beta.x, @max(beta.y, beta.z));
            if (q < 1e-4) break;
            if (q < 0.85) {
                if (rng.nextF32Open() > q) break;
                beta = beta.scale(1.0 / q);
            }
        }
    }

    return .{ .throughput = Vec3.zero(), .wo = wr, .bounces = bounces, .escaped_top = false };
}

/// Evaluate Heitz multi-scattering microfacet BSDF f(wi, wo) * |cos(theta_o)| via NEE at each bounce
pub fn evalHeitzBSDF(wi: Vec3, wo: Vec3, mat: MicrofacetMaterial, rng: *Rng, walks: u32) Vec3 {
    if (wi.z <= 1e-5) return Vec3.zero();
    var sum = Vec3.zero();
    const inv_walks = 1.0 / @as(f32, @floatFromInt(walks));

    var s: u32 = 0;
    while (s < walks) : (s += 1) {
        var wr = wi.neg();
        var h: f32 = 10.0;
        var beta = Vec3.splat(1.0);
        const step0 = sampleNextHeight(wr, h, mat.alpha_x, mat.alpha_y, rng.nextF32Open());
        if (step0.escaped) continue;
        h = step0.h;

        var bounce: u32 = 0;
        while (bounce < 10) : (bounce += 1) {
            const view = wr.neg();
            // Next-Event Estimation toward wo at current height h (assuming conductor reflection)
            if (wo.z > 1e-5) {
                const half = view.add(wo);
                const hlen = half.len();
                if (hlen > 1e-6) {
                    const wm_nee = half.scale(1.0 / hlen);
                    if (wm_nee.z > 1e-5) {
                        const d_wm = ggxD(wm_nee, mat.alpha_x, mat.alpha_y);
                        const g1_view = smithG1(view, mat.alpha_x, mat.alpha_y);
                        const g1_wo_h = smithG1Height(wo, h, mat.alpha_x, mat.alpha_y);
                        const denom = 4.0 * @max(@abs(view.z), 1e-4) * (1.0 + smithLambdaGGX(view, mat.alpha_x, mat.alpha_y));
                        // Wait: VNDF density is D(wm) * G1(view) * max(0, dot(view, wm)) / |view.z|
                        // Phase function p(view -> wo) = D(wm) * G1(view) / (4 * |view.z|) -> using Jacobian 1/(4*dot(wo,wm)) cancels dot!
                        _ = denom;
                        const phase = (d_wm * g1_view) / (4.0 * @max(@abs(view.z), 1e-4));
                        const f_nee = switch (mat.kind) {
                            .perfect_mirror => Vec3.splat(1.0),
                            .conductor => fr.fresnelConductorRgb(wo.dot(wm_nee), mat.eta, mat.k),
                            .dielectric => Vec3.splat(fr.fresnelDielectric(wo.dot(wm_nee), 1.0, mat.eta.y).f),
                        };
                        sum = sum.add(beta.mul(f_nee).scale(phase * g1_wo_h));
                    }
                }
            }

            // Continue random walk
            var wm = sampleGGXVNDF(view, mat.alpha_x, mat.alpha_y, rng.nextF32Open(), rng.nextF32Open());
            if (wm.dot(view) < 0.0) wm = wm.neg();
            const f_step = switch (mat.kind) {
                .perfect_mirror => Vec3.splat(1.0),
                .conductor => fr.fresnelConductorRgb(view.dot(wm), mat.eta, mat.k),
                .dielectric => Vec3.splat(fr.fresnelDielectric(view.dot(wm), 1.0, mat.eta.y).f),
            };
            beta = beta.mul(f_step);
            wr = wr.sub(wm.scale(2.0 * wr.dot(wm))).normalize();

            const step = sampleNextHeight(wr, h, mat.alpha_x, mat.alpha_y, rng.nextF32Open());
            if (step.escaped) break;
            h = step.h;
        }
    }

    return sum.scale(inv_walks);
}
