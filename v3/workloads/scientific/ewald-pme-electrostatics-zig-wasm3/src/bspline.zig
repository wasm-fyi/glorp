const std = @import("std");

/// Exact Cox-de Boor Cardinal B-spline weights M_order(u + k) and derivatives dM_order/du
/// for 0 <= u < 1 and k = 0 .. order-1 (Essmann et al. 1995).
pub fn evalBSplineExact(comptime order: usize, u: f64, weights: *[order]f64, derivs: *[order]f64) void {
    var m: [order]f64 = @splat(0.0);
    m[0] = u;
    m[1] = 1.0 - u;

    var n: usize = 3;
    while (n <= order) : (n += 1) {
        if (n == order) {
            // M'_order(u + k) = M_{order-1}(u + k) - M_{order-1}(u + k - 1)
            derivs[0] = m[0];
            var k: usize = 1;
            while (k < order - 1) : (k += 1) {
                derivs[k] = m[k] - m[k - 1];
            }
            derivs[order - 1] = -m[order - 2];
        }

        const fn_inv = 1.0 / @as(f64, @floatFromInt(n - 1));
        const fn_f: f64 = @floatFromInt(n);
        m[n - 1] = fn_inv * (1.0 - u) * m[n - 2];
        var j: usize = n - 2;
        while (j >= 1) : (j -= 1) {
            const fj: f64 = @floatFromInt(j);
            m[j] = fn_inv * ((u + fj) * m[j] + (fn_f - u - fj) * m[j - 1]);
        }
        m[0] = fn_inv * u * m[0];
    }

    for (0..order) |i| {
        weights[i] = m[i];
    }
}

/// Precompute Essmann Euler exponential spline modulus |b_n(k)|^(-2) for 1D grid size K.
pub fn computeSplineModuliExact(comptime order: usize, grid_n: usize, out_b2: []f64) void {
    var w: [order]f64 = undefined;
    var dw: [order]f64 = undefined;
    evalBSplineExact(order, 0.0, &w, &dw);

    const two_pi_over_n = 2.0 * std.math.pi / @as(f64, @floatFromInt(grid_n));
    for (0..grid_n) |k| {
        var sum_re: f64 = 0.0;
        var sum_im: f64 = 0.0;
        var j: usize = 0;
        while (j <= order - 2) : (j += 1) {
            const mj = w[j + 1];
            const angle = two_pi_over_n * @as(f64, @floatFromInt(k * j));
            sum_re += mj * @cos(angle);
            sum_im += mj * @sin(angle);
        }
        const denom = sum_re * sum_re + sum_im * sum_im;
        out_b2[k] = if (denom > 1e-18) 1.0 / denom else 0.0;
    }
}
