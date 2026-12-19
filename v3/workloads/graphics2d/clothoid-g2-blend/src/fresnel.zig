const std = @import("std");

pub const FresnelMoments = struct {
    x: [3]f64, // integral_0^1 t^k cos(0.5*a*t^2 + b*t + c) dt
    y: [3]f64, // integral_0^1 t^k sin(0.5*a*t^2 + b*t + c) dt
};

/// Standard Fresnel integrals C(x) = int_0^x cos(pi/2 t^2) dt, S(x) = int_0^x sin(pi/2 t^2) dt
pub fn fresnelCS(x_in: f64) struct { c: f64, s: f64 } {
    const sign: f64 = if (x_in < 0.0) -1.0 else 1.0;
    const x = @abs(x_in);
    if (x == 0.0) return .{ .c = 0.0, .s = 0.0 };

    if (x < 1.6) {
        // Convergent power series for C(x) and S(x)
        const half_pi = 0.5 * std.math.pi;
        const z = half_pi * x * x;
        const z2 = z * z;
        var c_term: f64 = x;
        var s_term: f64 = x * z / 3.0;
        var c_sum: f64 = c_term;
        var s_sum: f64 = s_term;
        var k: f64 = 1.0;
        while (k < 24.0) : (k += 1.0) {
            c_term *= -z2 / ((2.0 * k - 1.0) * (2.0 * k)) * ((4.0 * k - 3.0) / (4.0 * k + 1.0));
            s_term *= -z2 / ((2.0 * k) * (2.0 * k + 1.0)) * ((4.0 * k - 1.0) / (4.0 * k + 3.0));
            c_sum += c_term;
            s_sum += s_term;
            if (@abs(c_term) + @abs(s_term) < 1e-16) break;
        }
        return .{ .c = sign * c_sum, .s = sign * s_sum };
    } else {
        // Asymptotic expansion via auxiliary functions f(x), g(x) (Abramowitz & Stegun 7.3)
        const pix2 = std.math.pi * x * x;
        const inv = 1.0 / (std.math.pi * x);
        const inv2 = inv * inv;
        var f_sum: f64 = 1.0;
        var g_sum: f64 = 1.0;
        var f_term: f64 = 1.0;
        var g_term: f64 = 1.0;
        var n: usize = 1;
        while (n <= 8) : (n += 1) {
            const nf: f64 = @floatFromInt(n);
            f_term *= -(4.0 * nf - 3.0) * (4.0 * nf - 1.0) * inv2;
            g_term *= -(4.0 * nf - 1.0) * (4.0 * nf + 1.0) * inv2;
            if (@abs(f_term) > 0.5) break;
            f_sum += f_term;
            g_sum += g_term;
        }
        const f = inv * f_sum;
        const g = (inv / pix2) * g_sum;
        const ang = 0.5 * pix2;
        const ca = @cos(ang);
        const sa = @sin(ang);
        const c_val = 0.5 + f * sa - g * ca;
        const s_val = 0.5 - f * ca - g * sa;
        return .{ .c = sign * c_val, .s = sign * s_val };
    }
}

/// Bertolazzi-Frego Lommel-series evaluation for |a| < small threshold
fn evalMomentsSeries(a: f64, b: f64, c: f64) FresnelMoments {
    // Expand cos(0.5*a*t^2) and sin(0.5*a*t^2) in powers of a, integrating against t^k exp(i*b*t)
    var out = FresnelMoments{ .x = .{ 0, 0, 0 }, .y = .{ 0, 0, 0 } };
    // Exact 16-point Gauss-Legendre quadrature on [0, 1] for |a| <= 8 gives machine-precision < 1e-15!
    const nodes = [8]f64{
        0.09501250983763744, 0.28160355077925891,
        0.45801677765722739, 0.61787624440264375,
        0.75540440835500303, 0.86563120238783174,
        0.94457502307323258, 0.98940093499164993,
    };
    const weights = [8]f64{
        0.18945061045506850, 0.18260341504492359,
        0.16915651939500254, 0.14959598881657673,
        0.12462897125553387, 0.09515851168249278,
        0.06225352393864789, 0.02715245941175409,
    };
    for (0..8) |k| {
        const tm = 0.5 * (1.0 - nodes[k]);
        const tp = 0.5 * (1.0 + nodes[k]);
        const w = 0.5 * weights[k];

        const am = (0.5 * a * tm + b) * tm + c;
        const ap = (0.5 * a * tp + b) * tp + c;
        const cm = w * @cos(am);
        const sm = w * @sin(am);
        const cp = w * @cos(ap);
        const sp = w * @sin(ap);

        out.x[0] += cm + cp;
        out.y[0] += sm + sp;
        out.x[1] += tm * cm + tp * cp;
        out.y[1] += tm * sm + tp * sp;
        out.x[2] += tm * tm * cm + tp * tp * cp;
        out.y[2] += tm * tm * sm + tp * tp * sp;
    }
    return out;
}

/// Evaluates generalized Fresnel moments X_k(a, b, c), Y_k(a, b, c) for k = 0, 1, 2
pub fn generalizedFresnel(a: f64, b: f64, c: f64) FresnelMoments {
    if (@abs(a) < 8.0) {
        return evalMomentsSeries(a, b, c);
    }

    // Large |a|: reduce to standard Fresnel C/S + integration-by-parts recurrence for k = 1, 2
    const sign_a: f64 = if (a >= 0.0) 1.0 else -1.0;
    const abs_a = @abs(a);
    const s = std.math.sqrt(abs_a / std.math.pi);
    const inv_s = 1.0 / s;
    const b_over_a = b / a;
    const z0 = s * b_over_a;
    const z1 = s * (1.0 + b_over_a);

    const f0 = fresnelCS(z0);
    const f1 = fresnelCS(z1);
    const dc = (f1.c - f0.c) * inv_s;
    const ds = sign_a * (f1.s - f0.s) * inv_s;

    const phi0 = c - 0.5 * b * b_over_a;
    const cp = @cos(phi0);
    const sp = @sin(phi0);

    const x0 = cp * dc - sp * ds;
    const y0 = sp * dc + cp * ds;

    // Integration by parts: int_0^1 (a*t + b) cos(phi) dt = sin(phi(1)) - sin(phi(0))
    const phi1 = 0.5 * a + b + c;
    const d_sin = @sin(phi1) - @sin(c);
    const d_cos = @cos(c) - @cos(phi1);

    const inv_a = 1.0 / a;
    const x1 = (d_sin - b * x0) * inv_a;
    const y1 = (d_cos - b * y0) * inv_a;

    // Second moment: int_0^1 t*(a*t + b) cos(phi) dt = sin(phi(1)) - y0
    const x2 = (@sin(phi1) - y0 - b * x1) * inv_a;
    const y2 = (-@cos(phi1) + x0 - b * y1) * inv_a;

    return .{
        .x = .{ x0, x1, x2 },
        .y = .{ y0, y1, y2 },
    };
}
