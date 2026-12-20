const std = @import("std");

pub const MAX_STRIKES: usize = 16;

pub const SabrParams = struct {
    alpha: f64,
    beta: f64,
    rho: f64,
    nu: f64,
};

pub const SmilePoint = struct {
    strike: f64,
    mkt_vol: f64,
    weight: f64,
};

pub const CalibResult = struct {
    params: SabrParams,
    rmse_bps: f64,
    iters: u32,
    converged: bool,
    butterfly_ok: bool,
};

pub fn haganSabrVol(f: f64, k: f64, t: f64, p: SabrParams) f64 {
    const one_m_b = 1.0 - p.beta;
    const one_m_b2 = one_m_b * one_m_b;

    if (@abs(f - k) <= 1.0e-7 * @max(1.0, f)) {
        const f_pow = std.math.pow(f64, f, one_m_b);
        const f_pow2 = f_pow * f_pow;
        const term1 = (one_m_b2 * p.alpha * p.alpha) / (24.0 * f_pow2);
        const term2 = (p.rho * p.beta * p.nu * p.alpha) / (4.0 * f_pow);
        const term3 = ((2.0 - 3.0 * p.rho * p.rho) / 24.0) * p.nu * p.nu;
        return (p.alpha / f_pow) * (1.0 + (term1 + term2 + term3) * t);
    }

    const fk = f * k;
    const fk_half_pow = std.math.pow(f64, fk, 0.5 * one_m_b);
    const fk_pow = fk_half_pow * fk_half_pow;
    const log_fk = @log(f / k);
    const log_fk2 = log_fk * log_fk;
    const log_fk4 = log_fk2 * log_fk2;

    const denom_log = 1.0 + (one_m_b2 / 24.0) * log_fk2 + (one_m_b2 * one_m_b2 / 1920.0) * log_fk4;

    const z = (p.nu / p.alpha) * fk_half_pow * log_fk;
    var z_over_x: f64 = 1.0;
    if (@abs(z) > 1.0e-7) {
        const disc = @max(1.0e-15, 1.0 - 2.0 * p.rho * z + z * z);
        const num = @sqrt(disc) + z - p.rho;
        const den = 1.0 - p.rho;
        const x_z = @log(@max(1.0e-15, num / den));
        z_over_x = z / x_z;
    } else {
        // Second-order Taylor expansion of z / x(z) around z = 0
        z_over_x = 1.0 - 0.5 * p.rho * z + ((2.0 - 3.0 * p.rho * p.rho) / 12.0) * z * z;
    }

    const c1 = (one_m_b2 * p.alpha * p.alpha) / (24.0 * fk_pow);
    const c2 = (p.rho * p.beta * p.nu * p.alpha) / (4.0 * fk_half_pow);
    const c3 = ((2.0 - 3.0 * p.rho * p.rho) / 24.0) * p.nu * p.nu;

    return (p.alpha / (fk_half_pow * denom_log)) * z_over_x * (1.0 + (c1 + c2 + c3) * t);
}

// Fast inverse standard normal CDF (Acklam rational approximation, max rel err < 1.15e-9)
pub fn invNormCdf(p: f64) f64 {
    const a = [_]f64{
        -3.969683028665376e+01,
        2.209460984245205e+02,
        -2.759285104469687e+02,
        1.383577518672690e+02,
        -3.066479806614716e+01,
        2.506628277459239e+00,
    };
    const b = [_]f64{
        -5.447609879822406e+01,
        1.615858368580409e+02,
        -1.556989798598866e+02,
        6.680131188771972e+01,
        -1.328068155288572e+01,
    };
    const c = [_]f64{
        -7.784894002430293e-03,
        -3.223964580411365e-01,
        -2.400758277161838e+00,
        -2.549732539343734e+00,
        4.374664141464968e+00,
        2.938163982698783e+00,
    };
    const d = [_]f64{
        7.784695709041462e-03,
        3.224671290700398e-01,
        2.445134137142996e+00,
        3.754408661907416e+00,
    };
    const p_low = 0.02425;
    const p_high = 1.0 - p_low;

    if (p < p_low) {
        const q = @sqrt(-2.0 * @log(p));
        return (((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) /
            ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1.0);
    } else if (p <= p_high) {
        const q = p - 0.5;
        const r = q * q;
        return (((((a[0] * r + a[1]) * r + a[2]) * r + a[3]) * r + a[4]) * r + a[5]) * q /
            (((((b[0] * r + b[1]) * r + b[2]) * r + b[3]) * r + b[4]) * r + 1.0);
    } else {
        const q = @sqrt(-2.0 * @log(1.0 - p));
        return -(((((c[0] * q + c[1]) * q + c[2]) * q + c[3]) * q + c[4]) * q + c[5]) /
            ((((d[0] * q + d[1]) * q + d[2]) * q + d[3]) * q + 1.0);
    }
}

pub fn deltaToStrike(f: f64, t: f64, vol: f64, is_call: bool, abs_delta: f64) f64 {
    const sgn: f64 = if (is_call) 1.0 else -1.0;
    // Black-76 forward delta strike: K = F * exp(-sgn * N^-1(delta) * vol * sqrt(T) + 0.5 * vol^2 * T)
    const n_inv = invNormCdf(abs_delta);
    return f * @exp(-sgn * n_inv * vol * @sqrt(t) + 0.5 * vol * vol * t);
}

// Normal CDF for Black-76 butterfly no-arbitrage convexity check
fn normCdf(x: f64) f64 {
    // Abramowitz & Stegun 7.1.26 erfc approximation
    const z = @abs(x) * 0.7071067811865475;
    const t = 1.0 / (1.0 + 0.3275911 * z);
    const poly = t * (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
    const erfc_z = poly * @exp(-z * z);
    const cdf_abs = 1.0 - 0.5 * erfc_z;
    return if (x >= 0.0) cdf_abs else 1.0 - cdf_abs;
}

pub fn black76Call(f: f64, k: f64, t: f64, vol: f64) f64 {
    const s = vol * @sqrt(t);
    if (s <= 1.0e-12) return @max(0.0, f - k);
    const d1 = (@log(f / k) + 0.5 * s * s) / s;
    const d2 = d1 - s;
    return f * normCdf(d1) - k * normCdf(d2);
}

fn simdDotVec4(a: *const [MAX_STRIKES]f64, b: *const [MAX_STRIKES]f64, n: usize) f64 {
    var acc: @Vector(4, f64) = @splat(0.0);
    var i: usize = 0;
    while (i + 3 < n) : (i += 4) {
        const va: @Vector(4, f64) = a[i..][0..4].*;
        const vb: @Vector(4, f64) = b[i..][0..4].*;
        acc += va * vb;
    }
    var sum = @reduce(.Add, acc);
    while (i < n) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

fn solve3x3(mat_in: [3][3]f64, rhs_in: [3]f64) ?[3]f64 {
    var a = mat_in;
    var b = rhs_in;
    for (0..3) |col| {
        var piv = col;
        var max_v = @abs(a[col][col]);
        for (col + 1..3) |row| {
            const v = @abs(a[row][col]);
            if (v > max_v) {
                max_v = v;
                piv = row;
            }
        }
        if (max_v < 1.0e-18) return null;
        if (piv != col) {
            const tmp_r = a[col];
            a[col] = a[piv];
            a[piv] = tmp_r;
            const tmp_b = b[col];
            b[col] = b[piv];
            b[piv] = tmp_b;
        }
        const inv_diag = 1.0 / a[col][col];
        for (col + 1..3) |row| {
            const factor = a[row][col] * inv_diag;
            for (col..3) |c| {
                a[row][c] -= factor * a[col][c];
            }
            b[row] -= factor * b[col];
        }
    }
    var x: [3]f64 = undefined;
    var i: usize = 3;
    while (i > 0) {
        i -= 1;
        var s = b[i];
        for (i + 1..3) |c| {
            s -= a[i][c] * x[c];
        }
        x[i] = s / a[i][i];
    }
    return x;
}

fn evalResiduals(
    f: f64,
    t: f64,
    pts: []const SmilePoint,
    p: SabrParams,
    out_r: *[MAX_STRIKES]f64,
) f64 {
    const n = pts.len;
    for (0..n) |i| {
        const mod_v = haganSabrVol(f, pts[i].strike, t, p);
        out_r[i] = pts[i].weight * (mod_v - pts[i].mkt_vol);
    }
    return simdDotVec4(out_r, out_r, n);
}

pub fn calibrateSabrLM(
    f: f64,
    t: f64,
    beta: f64,
    pts: []const SmilePoint,
    init: SabrParams,
) CalibResult {
    const n = pts.len;
    var cur = SabrParams{
        .alpha = std.math.clamp(init.alpha, 1.0e-5, 5.0),
        .beta = beta,
        .rho = std.math.clamp(init.rho, -0.98, 0.98),
        .nu = std.math.clamp(init.nu, 1.0e-4, 5.0),
    };

    var r: [MAX_STRIKES]f64 = @splat(0.0);
    var r_cand: [MAX_STRIKES]f64 = @splat(0.0);
    var j_cols: [3][MAX_STRIKES]f64 = @splat(@splat(0.0));

    var sse = evalResiduals(f, t, pts, cur, &r);
    var lambda: f64 = 1.0e-3;
    var iters: u32 = 0;
    var converged = false;

    for (0..60) |iter| {
        iters = @intCast(iter + 1);
        if (sse < 1.0e-15) {
            converged = true;
            break;
        }

        // Central finite-difference Jacobian columns wrt (alpha, rho, nu)
        const h_a = 1.0e-6 * @max(1.0e-3, cur.alpha);
        const h_r = 1.0e-6;
        const h_n = 1.0e-6 * @max(1.0e-3, cur.nu);
        const steps = [3]f64{ h_a, h_r, h_n };

        for (0..3) |col| {
            var p_plus = cur;
            var p_minus = cur;
            switch (col) {
                0 => {
                    p_plus.alpha += steps[0];
                    p_minus.alpha = @max(1.0e-6, cur.alpha - steps[0]);
                },
                1 => {
                    p_plus.rho = @min(0.995, cur.rho + steps[1]);
                    p_minus.rho = @max(-0.995, cur.rho - steps[1]);
                },
                else => {
                    p_plus.nu += steps[2];
                    p_minus.nu = @max(1.0e-6, cur.nu - steps[2]);
                },
            }
            const span = switch (col) {
                0 => p_plus.alpha - p_minus.alpha,
                1 => p_plus.rho - p_minus.rho,
                else => p_plus.nu - p_minus.nu,
            };
            for (0..n) |i| {
                const vp = haganSabrVol(f, pts[i].strike, t, p_plus);
                const vm = haganSabrVol(f, pts[i].strike, t, p_minus);
                j_cols[col][i] = pts[i].weight * (vp - vm) / span;
            }
        }

        // Normal equations A = J^T J (SIMD128 dot), g = -J^T r
        var a_mat: [3][3]f64 = undefined;
        var g_vec: [3]f64 = undefined;
        for (0..3) |row| {
            g_vec[row] = -simdDotVec4(&j_cols[row], &r, n);
            for (row..3) |col| {
                const dot = simdDotVec4(&j_cols[row], &j_cols[col], n);
                a_mat[row][col] = dot;
                a_mat[col][row] = dot;
            }
        }

        var accepted = false;
        for (0..10) |_| {
            var damped = a_mat;
            for (0..3) |d| {
                damped[d][d] += lambda * @max(1.0e-8, a_mat[d][d]);
            }
            if (solve3x3(damped, g_vec)) |delta| {
                const step_norm = @abs(delta[0]) + @abs(delta[1]) + @abs(delta[2]);
                if (step_norm < 1.0e-11) {
                    converged = true;
                    accepted = true;
                    break;
                }
                const cand = SabrParams{
                    .alpha = std.math.clamp(cur.alpha + delta[0], 1.0e-5, 5.0),
                    .beta = beta,
                    .rho = std.math.clamp(cur.rho + delta[1], -0.985, 0.985),
                    .nu = std.math.clamp(cur.nu + delta[2], 1.0e-4, 5.0),
                };
                const sse_cand = evalResiduals(f, t, pts, cand, &r_cand);
                if (sse_cand < sse) {
                    const rel_imp = (sse - sse_cand) / @max(1.0e-16, sse);
                    cur = cand;
                    r = r_cand;
                    sse = sse_cand;
                    lambda = @max(1.0e-7, lambda * 0.35);
                    accepted = true;
                    if (rel_imp < 1.0e-10 and sse < 1.0e-8) {
                        converged = true;
                    }
                    break;
                }
            }
            lambda = @min(1.0e8, lambda * 4.0);
        }
        if (converged or !accepted) break;
    }

    var w_sum: f64 = 0.0;
    for (0..n) |i| w_sum += pts[i].weight * pts[i].weight;
    const rmse_bps = @sqrt(sse / @max(1.0, w_sum)) * 10000.0;

    // Check discrete call butterfly convexity C(K-h) - 2*C(K) + C(K+h) >= 0 across calibrated wing
    var butterfly_ok = true;
    const h_k = 0.02 * f;
    for (0..5) |b_idx| {
        const k_mid = f * (0.80 + 0.10 * @as(f64, @floatFromInt(b_idx)));
        const c_lo = black76Call(f, k_mid - h_k, t, haganSabrVol(f, k_mid - h_k, t, cur));
        const c_md = black76Call(f, k_mid, t, haganSabrVol(f, k_mid, t, cur));
        const c_hi = black76Call(f, k_mid + h_k, t, haganSabrVol(f, k_mid + h_k, t, cur));
        if (c_lo - 2.0 * c_md + c_hi < -1.0e-10 * f) {
            butterfly_ok = false;
        }
    }

    return CalibResult{
        .params = cur,
        .rmse_bps = rmse_bps,
        .iters = iters,
        .converged = converged or rmse_bps < 2.5,
        .butterfly_ok = butterfly_ok,
    };
}
