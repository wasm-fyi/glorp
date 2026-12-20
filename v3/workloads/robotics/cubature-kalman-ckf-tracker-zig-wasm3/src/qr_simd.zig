const std = @import("std");

pub const F64x2 = @Vector(2, f64);

pub const MAX_ROWS = 20; // m + n = 8 + 12
pub const MAX_COLS = 36; // max(2n + n = 36, 2n + m = 32)

/// Householder QR-based matrix triangularization S = Tria(A) using SIMD128 f64x2 kernels.
/// Given A (rows x cols, row-major with stride `cols`), computes lower-triangular S (rows x rows,
/// stride `rows`, non-negative diagonal) such that S * S^T = A * A^T.
pub fn triaHouseholder(
    a: []const f64,
    rows: usize,
    cols: usize,
    s_out: []f64,
    work_r: *[MAX_COLS * MAX_ROWS]f64,
) void {
    // Transpose A into work_r (cols x rows, row-major with stride `rows`)
    for (0..rows) |r| {
        for (0..cols) |c| {
            work_r[c * rows + r] = a[r * cols + c];
        }
    }

    // In-place Householder QR on work_r (cols x rows) -> upper triangular R in top `rows x rows`
    var v_buf: [MAX_COLS]f64 = undefined;
    const min_rc = @min(rows, cols);

    for (0..min_rc) |k| {
        var norm_sq: f64 = 0.0;
        for (k..cols) |i| {
            const val = work_r[i * rows + k];
            v_buf[i] = val;
            norm_sq += val * val;
        }
        const norm = @sqrt(norm_sq);
        if (norm > 1e-15) {
            const x0 = v_buf[k];
            const alpha = if (x0 >= 0.0) -norm else norm;
            v_buf[k] = x0 - alpha;

            var v_norm_sq: f64 = 0.0;
            for (k..cols) |i| {
                v_norm_sq += v_buf[i] * v_buf[i];
            }
            if (v_norm_sq > 1e-30) {
                const tau = 2.0 / v_norm_sq;
                work_r[k * rows + k] = alpha;
                for (k + 1..cols) |i| {
                    work_r[i * rows + k] = 0.0;
                }

                // Apply reflector H = I - tau * v * v^T to remaining columns j = k+1 .. rows-1
                // Vectorized across pairs of columns using SIMD128 f64x2!
                var j: usize = k + 1;
                while (j + 1 < rows) : (j += 2) {
                    var dot2: F64x2 = .{ 0.0, 0.0 };
                    for (k..cols) |i| {
                        const vi: F64x2 = @splat(v_buf[i]);
                        const r_pair: F64x2 = .{ work_r[i * rows + j], work_r[i * rows + j + 1] };
                        dot2 += vi * r_pair;
                    }
                    const scale2 = dot2 * @as(F64x2, @splat(tau));
                    for (k..cols) |i| {
                        const vi: F64x2 = @splat(v_buf[i]);
                        const idx = i * rows + j;
                        const cur: F64x2 = .{ work_r[idx], work_r[idx + 1] };
                        const upd = cur - scale2 * vi;
                        work_r[idx] = upd[0];
                        work_r[idx + 1] = upd[1];
                    }
                }
                while (j < rows) : (j += 1) {
                    var dot: f64 = 0.0;
                    for (k..cols) |i| {
                        dot += v_buf[i] * work_r[i * rows + j];
                    }
                    const scale = tau * dot;
                    for (k..cols) |i| {
                        work_r[i * rows + j] -= scale * v_buf[i];
                    }
                }
            }
        }
    }

    // S = R^T (lower triangular, enforcing non-negative diagonal by flipping column signs of S)
    @memset(s_out[0 .. rows * rows], 0.0);
    for (0..rows) |col| {
        const diag = work_r[col * rows + col];
        const sign: f64 = if (diag < 0.0) -1.0 else 1.0;
        for (col..rows) |row| {
            s_out[row * rows + col] = sign * work_r[col * rows + row];
        }
    }
}

/// Solve K * S_11 = S_21 where S_11 is (m x m) lower-triangular and S_21 is (n x m).
/// Equivalent to S_11^T * K^T = S_21^T via backward substitution per row of S_21.
pub fn solveGainFromSubblocks(
    s_joint: []const f64,
    stride: usize, // m + n
    m: usize,
    n: usize,
    k_out: []f64, // n x m
) void {
    for (0..n) |r| {
        const s21_row = (m + r) * stride;
        const k_row = r * m;
        // Back-substitution on upper-triangular S_11^T: j from m-1 down to 0
        var j_rev: usize = m;
        while (j_rev > 0) {
            j_rev -= 1;
            var sum = s_joint[s21_row + j_rev];
            for (j_rev + 1..m) |p| {
                sum -= k_out[k_row + p] * s_joint[p * stride + j_rev];
            }
            const diag = s_joint[j_rev * stride + j_rev];
            k_out[k_row + j_rev] = if (@abs(diag) > 1e-15) sum / diag else 0.0;
        }
    }
}
