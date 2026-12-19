const std = @import("std");
const math = std.math;

pub fn wrapAngle(a: f64) f64 {
    var x = a;
    const two_pi = 2.0 * math.pi;
    while (x > math.pi) x -= two_pi;
    while (x <= -math.pi) x += two_pi;
    return x;
}

/// Lower-triangular Cholesky decomposition A = L * L^T for N x N symmetric PSD matrix.
/// Applies adaptive diagonal jitter if near-singular.
pub fn cholesky(comptime N: usize, a_in: [N][N]f64) [N][N]f64 {
    var jitter: f64 = 0.0;
    var attempt: usize = 0;
    while (attempt < 6) : (attempt += 1) {
        var l: [N][N]f64 = std.mem.zeroes([N][N]f64);
        var ok = true;
        for (0..N) |i| {
            for (0..i + 1) |j| {
                var sum: f64 = a_in[i][j];
                if (i == j) sum += jitter;
                var k: usize = 0;
                while (k + 2 <= j) : (k += 2) {
                    const va: @Vector(2, f64) = .{ l[i][k], l[i][k + 1] };
                    const vb: @Vector(2, f64) = .{ l[j][k], l[j][k + 1] };
                    const prod = va * vb;
                    sum -= prod[0] + prod[1];
                }
                while (k < j) : (k += 1) {
                    sum -= l[i][k] * l[j][k];
                }
                if (i == j) {
                    if (sum <= 1e-15 or !math.isFinite(sum)) {
                        ok = false;
                        break;
                    }
                    l[i][j] = @sqrt(sum);
                } else {
                    l[i][j] = sum / l[j][j];
                }
            }
            if (!ok) break;
        }
        if (ok) return l;
        jitter = if (jitter == 0.0) 1e-9 else jitter * 100.0;
    }

    var fallback: [N][N]f64 = std.mem.zeroes([N][N]f64);
    for (0..N) |i| fallback[i][i] = 1e-3;
    return fallback;
}

/// Solves L * y = b and L^T * x = y for SPD matrix A = L * L^T.
pub fn cholSolveVec(comptime N: usize, l: [N][N]f64, b: [N]f64) [N]f64 {
    var y: [N]f64 = std.mem.zeroes([N]f64);
    for (0..N) |i| {
        var s = b[i];
        for (0..i) |k| s -= l[i][k] * y[k];
        y[i] = s / l[i][i];
    }
    var x: [N]f64 = std.mem.zeroes([N]f64);
    var ii: usize = N;
    while (ii > 0) {
        ii -= 1;
        var s = y[ii];
        for (ii + 1..N) |k| s -= l[k][ii] * x[k];
        x[ii] = s / l[ii][ii];
    }
    return x;
}

/// Solves X * A = B (i.e. K = P_xz * P_zz^-1) using Cholesky factor L of A = P_zz.
pub fn solveRightSpd(comptime NX: usize, comptime NZ: usize, p_xz: [NX][NZ]f64, p_zz: [NZ][NZ]f64) [NX][NZ]f64 {
    const l = cholesky(NZ, p_zz);
    var k_mat: [NX][NZ]f64 = std.mem.zeroes([NX][NZ]f64);
    for (0..NX) |r| {
        k_mat[r] = cholSolveVec(NZ, l, p_xz[r]);
    }
    return k_mat;
}

/// Symmetrizes a square matrix in place.
pub fn symmetrize(comptime N: usize, m: *[N][N]f64) void {
    for (0..N) |i| {
        for (i + 1..N) |j| {
            const avg = 0.5 * (m[i][j] + m[j][i]);
            m[i][j] = avg;
            m[j][i] = avg;
        }
    }
}
