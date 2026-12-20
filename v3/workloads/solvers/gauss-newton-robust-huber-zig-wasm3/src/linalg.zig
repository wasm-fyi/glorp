const std = @import("std");

pub const F64x2 = @Vector(2, f64);

pub fn dotSimd(a: []const f64, b: []const f64) f64 {
    var acc: F64x2 = @splat(0.0);
    var i: usize = 0;
    while (i + 2 <= a.len) : (i += 2) {
        const va: F64x2 = a[i..][0..2].*;
        const vb: F64x2 = b[i..][0..2].*;
        acc += va * vb;
    }
    var sum = acc[0] + acc[1];
    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

pub fn normSqSimd(a: []const f64) f64 {
    return dotSimd(a, a);
}

/// Solve min_x ||A x - b||_2 for m x p matrix A (m >= p, column-major in col_buf)
/// using Householder QR decomposition in-place on `a_cols` (p columns of length m)
/// and `rhs` (length m). Writes solution into `x_out` (length p).
pub fn solveHouseholderQR(
    a_cols: []f64,
    rhs: []f64,
    m: usize,
    p: usize,
    x_out: []f64,
) bool {
    for (0..p) |k| {
        const col = a_cols[k * m .. (k + 1) * m];
        const tail = col[k..m];
        const norm_x = @sqrt(normSqSimd(tail));
        if (norm_x < 1e-14 or !std.math.isFinite(norm_x)) {
            return false;
        }
        const x0 = col[k];
        const alpha = if (x0 >= 0.0) -norm_x else norm_x;
        const v0 = x0 - alpha;
        col[k] = v0;

        // Compute beta = 2 / ||v||^2
        const v_norm_sq = normSqSimd(col[k..m]);
        if (v_norm_sq < 1e-28) return false;
        const beta = 2.0 / v_norm_sq;

        // Apply Householder reflector to remaining columns j = k+1 .. p-1
        for (k + 1..p) |j| {
            const cj = a_cols[j * m .. (j + 1) * m];
            const dot = dotSimd(col[k..m], cj[k..m]);
            const scale = beta * dot;
            const vs: F64x2 = @splat(scale);
            var idx: usize = k;
            while (idx + 2 <= m) : (idx += 2) {
                const vc: F64x2 = cj[idx..][0..2].*;
                const vv: F64x2 = col[idx..][0..2].*;
                cj[idx..][0..2].* = vc - vs * vv;
            }
            while (idx < m) : (idx += 1) {
                cj[idx] -= scale * col[idx];
            }
        }

        // Apply Householder reflector to rhs
        const r_dot = dotSimd(col[k..m], rhs[k..m]);
        const r_scale = beta * r_dot;
        const rvs: F64x2 = @splat(r_scale);
        var idx: usize = k;
        while (idx + 2 <= m) : (idx += 2) {
            const vr: F64x2 = rhs[idx..][0..2].*;
            const vv: F64x2 = col[idx..][0..2].*;
            rhs[idx..][0..2].* = vr - rvs * vv;
        }
        while (idx < m) : (idx += 1) {
            rhs[idx] -= r_scale * col[idx];
        }

        // Store R[k, k] = alpha in col[k]
        col[k] = alpha;
    }

    // Back-substitution on upper triangular R
    var ki: usize = p;
    while (ki > 0) {
        ki -= 1;
        var sum = rhs[ki];
        for (ki + 1..p) |j| {
            sum -= a_cols[j * m + ki] * x_out[j];
        }
        const diag = a_cols[ki * m + ki];
        if (@abs(diag) < 1e-13) return false;
        x_out[ki] = sum / diag;
    }
    return true;
}
