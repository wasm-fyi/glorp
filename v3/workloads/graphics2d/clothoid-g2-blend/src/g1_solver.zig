const std = @import("std");
const fresnel = @import("fresnel.zig");

pub const ClothoidSeg = struct {
    x0: f64,
    y0: f64,
    theta0: f64,
    kappa0: f64,
    dk: f64, // curvature rate kappa'
    len: f64,

    pub fn eval(self: ClothoidSeg, s: f64) struct { x: f64, y: f64, theta: f64, kappa: f64 } {
        const mom = fresnel.generalizedFresnel(self.dk * s * s, self.kappa0 * s, self.theta0);
        return .{
            .x = self.x0 + s * mom.x[0],
            .y = self.y0 + s * mom.y[0],
            .theta = self.theta0 + s * (self.kappa0 + 0.5 * self.dk * s),
            .kappa = self.kappa0 + self.dk * s,
        };
    }
};

inline fn wrapAngle(a_in: f64) f64 {
    var a = a_in;
    while (a > std.math.pi) a -= 2.0 * std.math.pi;
    while (a <= -std.math.pi) a += 2.0 * std.math.pi;
    return a;
}

/// Bertolazzi-Frego fast G1 Hermite clothoid solver:
/// connects (x0, y0, theta0) to (x1, y1, theta1) with exact C1+tangent continuity
pub fn solveG1Clothoid(x0: f64, y0: f64, theta0: f64, x1: f64, y1: f64, theta1: f64) ClothoidSeg {
    const dx = x1 - x0;
    const dy = y1 - y0;
    const r = @sqrt(dx * dx + dy * dy);
    if (r < 1e-12) {
        return .{ .x0 = x0, .y0 = y0, .theta0 = theta0, .kappa0 = 0, .dk = 0, .len = 0 };
    }

    const phi = std.math.atan2(dy, dx);
    const phi0 = wrapAngle(theta0 - phi);
    const phi1 = wrapAngle(theta1 - phi);
    const delta = phi1 - phi0;

    // Initial guess for A (Bertolazzi 2015 heuristic)
    const t_avg = phi0 + phi1;
    var A: f64 = 2.4 * t_avg;
    if (@abs(A) > 2.0 * std.math.pi) A = std.math.clamp(A, -6.0, 6.0);

    for (0..25) |_| {
        const mom = fresnel.generalizedFresnel(2.0 * A, delta - A, phi0);
        // g(A) = Y_0 * cos - X_0 * sin; in rotated frame phi = 0, residual is Y_0(2A, delta-A, phi0)
        // Wait: with X_0 = int cos, Y_0 = int sin in chord frame (phi=0), endpoint matches when Y_0 = 0 and L = r / X_0!
        const g = mom.y[0];
        if (@abs(g) < 1e-13) break;
        // d/dA [sin(A*t^2 + (delta-A)*t + phi0)] = (t^2 - t) * cos(...) -> dg/dA = X_2 - X_1
        const dg = mom.x[2] - mom.x[1];
        if (@abs(dg) < 1e-13) break;
        var step = g / dg;
        step = std.math.clamp(step, -1.0, 1.0);
        A -= step;
        if (@abs(step) < 1e-13) break;
    }

    const mom_f = fresnel.generalizedFresnel(2.0 * A, delta - A, phi0);
    const len = if (@abs(mom_f.x[0]) > 1e-9) r / mom_f.x[0] else r;
    const inv_l = 1.0 / @max(len, 1e-9);
    const kappa0 = (delta - A) * inv_l;
    const dk = 2.0 * A * inv_l * inv_l;

    return .{
        .x0 = x0,
        .y0 = y0,
        .theta0 = theta0,
        .kappa0 = kappa0,
        .dk = dk,
        .len = len,
    };
}
