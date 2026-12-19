const std = @import("std");
const g1 = @import("g1_solver.zig");

pub const G2Pose = struct {
    x: f64,
    y: f64,
    theta: f64,
    kappa: f64,
};

pub const G2Spline3 = struct {
    s0: g1.ClothoidSeg,
    sm: g1.ClothoidSeg,
    s1: g1.ClothoidSeg,
    total_len: f64,
    pos_err: f64,
    theta_err: f64,
    kappa_err: f64,
};

inline fn wrapAngle(a_in: f64) f64 {
    var a = a_in;
    while (a > std.math.pi) a -= 2.0 * std.math.pi;
    while (a <= -std.math.pi) a += 2.0 * std.math.pi;
    return a;
}

/// Evaluates a candidate 3-arc clothoid given transition arc lengths (L0, L1) and join curvatures (km0, km1)
fn build3ArcCandidate(p0: G2Pose, p1: G2Pose, L0: f64, L1: f64, km0: f64, km1: f64) struct {
    s0: g1.ClothoidSeg,
    sm: g1.ClothoidSeg,
    s1: g1.ClothoidSeg,
    dk_err0: f64,
    dk_err1: f64,
} {
    const dk0 = (km0 - p0.kappa) / L0;
    const s0 = g1.ClothoidSeg{
        .x0 = p0.x,
        .y0 = p0.y,
        .theta0 = p0.theta,
        .kappa0 = p0.kappa,
        .dk = dk0,
        .len = L0,
    };
    const e0 = s0.eval(L0);

    const dk1 = (p1.kappa - km1) / L1;
    // Reverse evaluation of s1 backwards from p1 by length L1
    const s1_back = g1.ClothoidSeg{
        .x0 = p1.x,
        .y0 = p1.y,
        .theta0 = p1.theta + std.math.pi,
        .kappa0 = -p1.kappa,
        .dk = dk1,
        .len = L1,
    };
    const e1_back = s1_back.eval(L1);
    const x1_start = e1_back.x;
    const y1_start = e1_back.y;
    const th1_start = wrapAngle(e1_back.theta - std.math.pi);

    const s1 = g1.ClothoidSeg{
        .x0 = x1_start,
        .y0 = y1_start,
        .theta0 = th1_start,
        .kappa0 = km1,
        .dk = dk1,
        .len = L1,
    };

    const sm = g1.solveG1Clothoid(e0.x, e0.y, e0.theta, x1_start, y1_start, th1_start);
    const sm_k0 = sm.kappa0;
    const sm_k1 = sm.kappa0 + sm.dk * sm.len;

    return .{
        .s0 = s0,
        .sm = sm,
        .s1 = s1,
        .dk_err0 = sm_k0 - km0,
        .dk_err1 = sm_k1 - km1,
    };
}

/// Bertolazzi-Frego 3-arc G2 Hermite clothoid solver:
/// Solves for intermediate curvatures (km0, km1) at the join knots of (L0, Lm, L1)
/// so that position, tangent angle, and curvature are globally G2 continuous.
pub fn solveG2Blend3Arc(p0: G2Pose, p1: G2Pose) G2Spline3 {
    const chord = @sqrt((p1.x - p0.x) * (p1.x - p0.x) + (p1.y - p0.y) * (p1.y - p0.y));
    const L0 = @max(0.24 * chord, 1.0);
    const L1 = @max(0.24 * chord, 1.0);

    const base_g1 = g1.solveG1Clothoid(p0.x, p0.y, p0.theta, p1.x, p1.y, p1.theta);
    var km0 = base_g1.kappa0 + base_g1.dk * (0.25 * base_g1.len);
    var km1 = base_g1.kappa0 + base_g1.dk * (0.75 * base_g1.len);

    // Damped Newton-Raphson on (km0, km1) to zero curvature jumps at both internal knots
    const eps = 1e-6;
    for (0..20) |_| {
        const c = build3ArcCandidate(p0, p1, L0, L1, km0, km1);
        const f0 = c.dk_err0;
        const f1 = c.dk_err1;
        const norm2 = f0 * f0 + f1 * f1;
        if (norm2 < 1e-22) break;

        const c_k0 = build3ArcCandidate(p0, p1, L0, L1, km0 + eps, km1);
        const c_k1 = build3ArcCandidate(p0, p1, L0, L1, km0, km1 + eps);

        const j00 = (c_k0.dk_err0 - f0) / eps;
        const j10 = (c_k0.dk_err1 - f1) / eps;
        const j01 = (c_k1.dk_err0 - f0) / eps;
        const j11 = (c_k1.dk_err1 - f1) / eps;

        const det = j00 * j11 - j01 * j10;
        if (@abs(det) < 1e-14) break;

        const d0 = (-f0 * j11 + f1 * j01) / det;
        const d1 = (-j00 * f1 + j10 * f0) / det;

        var alpha: f64 = 1.0;
        while (alpha > 0.05) : (alpha *= 0.5) {
            const ct = build3ArcCandidate(p0, p1, L0, L1, km0 + alpha * d0, km1 + alpha * d1);
            if (ct.dk_err0 * ct.dk_err0 + ct.dk_err1 * ct.dk_err1 < norm2) {
                km0 += alpha * d0;
                km1 += alpha * d1;
                break;
            }
        }
        if (alpha <= 0.05) break;
    }

    const fin = build3ArcCandidate(p0, p1, L0, L1, km0, km1);
    const end_pt = fin.s1.eval(fin.s1.len);
    const pos_err = @sqrt((end_pt.x - p1.x) * (end_pt.x - p1.x) + (end_pt.y - p1.y) * (end_pt.y - p1.y));
    const theta_err = @abs(wrapAngle(end_pt.theta - p1.theta));
    const kappa_err = @abs(fin.dk_err0) + @abs(fin.dk_err1) + @abs(end_pt.kappa - p1.kappa);

    return .{
        .s0 = fin.s0,
        .sm = fin.sm,
        .s1 = fin.s1,
        .total_len = fin.s0.len + fin.sm.len + fin.s1.len,
        .pos_err = pos_err,
        .theta_err = theta_err,
        .kappa_err = kappa_err,
    };
}
