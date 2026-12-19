//! Thin SVD (via adaptive tall one-sided Jacobi) and Householder QR for TT-SVD and TT-rounding.

const std = @import("std");
const simd = @import("simd_ops.zig");

/// Row-major matrix view/buffer helper -> column-major SVD output.
/// Computes thin SVD A = U * diag(sigma) * V^T for any shape (m x n), with k = min(m, n).
/// `u_out` has shape m x k (row-major), `sigma_out` has length k, `vt_out` has shape k x n (row-major).
pub fn thinSvdRowMajor(
    alloc: std.mem.Allocator,
    a_rm: []const f64,
    m: usize,
    n: usize,
    u_out: []f64,
    sigma_out: []f64,
    vt_out: []f64,
) void {
    const transposed = m < n;
    const rows = if (transposed) n else m;
    const cols = if (transposed) m else n;
    // Now rows >= cols always!
    // Column-major working matrices U_cm (rows x cols) and V_cm (cols x cols)
    const ld_u = (rows + 1) & ~@as(usize, 1);
    const ld_v = (cols + 1) & ~@as(usize, 1);
    const u_cm = alloc.alloc(f64, ld_u * cols) catch unreachable;
    const v_cm = alloc.alloc(f64, ld_v * cols) catch unreachable;
    defer alloc.free(u_cm);
    defer alloc.free(v_cm);

    @memset(u_cm, 0.0);
    @memset(v_cm, 0.0);

    if (!transposed) {
        for (0..m) |r| {
            for (0..n) |c| {
                u_cm[c * ld_u + r] = a_rm[r * n + c];
            }
        }
    } else {
        // Store A^T into u_cm (shape n x m)
        for (0..m) |r| {
            for (0..n) |c| {
                u_cm[r * ld_u + c] = a_rm[r * n + c];
            }
        }
    }

    for (0..cols) |j| {
        v_cm[j * ld_v + j] = 1.0;
    }

    // Pre-order columns by descending norm
    const norms = alloc.alloc(f64, cols) catch unreachable;
    defer alloc.free(norms);
    for (0..cols) |j| {
        norms[j] = @sqrt(simd.norm2Sq(u_cm[j * ld_u ..][0..rows]));
    }
    for (0..cols) |i| {
        var best = i;
        for (i + 1..cols) |j| {
            if (norms[j] > norms[best]) best = j;
        }
        if (best != i) {
            const tn = norms[i];
            norms[i] = norms[best];
            norms[best] = tn;
            swapCols(u_cm, ld_u, rows, i, best);
            swapCols(v_cm, ld_v, cols, i, best);
        }
    }

    // Cyclic one-sided Jacobi sweeps
    const tol: f64 = 1e-13;
    const max_sweeps: usize = 24;
    for (0..max_sweeps) |_| {
        var converged = true;
        var p: usize = 0;
        while (p + 1 < cols) : (p += 1) {
            var q: usize = p + 1;
            while (q < cols) : (q += 1) {
                const g = simd.gram3(u_cm[p * ld_u ..][0..rows], u_cm[q * ld_u ..][0..rows]);
                const denom_sq = g.pp * g.qq;
                if (denom_sq <= 1e-300) continue;
                if (@abs(g.pq) > tol * @sqrt(denom_sq)) {
                    converged = false;
                    const tau = (g.qq - g.pp) / (2.0 * g.pq);
                    const t = if (tau >= 0.0)
                        1.0 / (tau + @sqrt(1.0 + tau * tau))
                    else
                        -1.0 / (-tau + @sqrt(1.0 + tau * tau));
                    const c = 1.0 / @sqrt(1.0 + t * t);
                    const s = t * c;
                    simd.rotatePair(u_cm[p * ld_u ..][0..rows], u_cm[q * ld_u ..][0..rows], c, s);
                    simd.rotatePair(v_cm[p * ld_v ..][0..cols], v_cm[q * ld_v ..][0..cols], c, s);
                }
            }
        }
        if (converged) break;
    }

    // Extract singular values and normalize U_cm columns
    for (0..cols) |j| {
        const s = @sqrt(simd.norm2Sq(u_cm[j * ld_u ..][0..rows]));
        sigma_out[j] = s;
        if (s > 1e-15) {
            simd.scaleSlice(u_cm[j * ld_u ..][0..rows], 1.0 / s);
        }
    }

    // Sort singular values descending
    for (0..cols) |i| {
        var best = i;
        for (i + 1..cols) |j| {
            if (sigma_out[j] > sigma_out[best]) best = j;
        }
        if (best != i) {
            const ts = sigma_out[i];
            sigma_out[i] = sigma_out[best];
            sigma_out[best] = ts;
            swapCols(u_cm, ld_u, rows, i, best);
            swapCols(v_cm, ld_v, cols, i, best);
        }
    }

    // Emit row-major U (m x k) and V^T (k x n)
    if (!transposed) {
        // rows = m, cols = n = k
        for (0..m) |r| {
            for (0..cols) |c| {
                u_out[r * cols + c] = u_cm[c * ld_u + r];
            }
        }
        for (0..cols) |r| {
            for (0..n) |c| {
                // V^T[r, c] = V[c, r]
                vt_out[r * n + c] = v_cm[r * ld_v + c];
            }
        }
    } else {
        // A^T = U_cm * S * V_cm^T => A = V_cm * S * U_cm^T
        // So U = V_cm (m x k) and V^T = U_cm^T (k x n)
        for (0..m) |r| {
            for (0..cols) |c| {
                u_out[r * cols + c] = v_cm[c * ld_v + r];
            }
        }
        for (0..cols) |r| {
            for (0..n) |c| {
                vt_out[r * n + c] = u_cm[r * ld_u + c];
            }
        }
    }
}

/// Thin Modified Gram-Schmidt QR of row-major matrix A (m x n, m >= n) -> Q (m x n), R (n x n).
pub fn thinQrRowMajor(
    alloc: std.mem.Allocator,
    a_rm: []const f64,
    m: usize,
    n: usize,
    q_rm: []f64,
    r_rm: []f64,
) void {
    const k = @min(m, n);
    // Work in column-major for SIMD dot/rotate efficiency
    const ld = (m + 1) & ~@as(usize, 1);
    const q_cm = alloc.alloc(f64, ld * k) catch unreachable;
    defer alloc.free(q_cm);
    @memset(q_cm, 0.0);
    @memset(r_rm[0 .. k * n], 0.0);

    for (0..k) |j| {
        for (0..m) |i| {
            q_cm[j * ld + i] = a_rm[i * n + j];
        }
    }

    for (0..k) |j| {
        const col_j = q_cm[j * ld ..][0..m];
        // Re-orthogonalize twice (MGS2) for numerical stability
        for (0..2) |_| {
            for (0..j) |i| {
                const col_i = q_cm[i * ld ..][0..m];
                const proj = simd.dot(col_i, col_j);
                r_rm[i * n + j] += proj;
                for (0..m) |row| {
                    col_j[row] -= proj * col_i[row];
                }
            }
        }
        const norm = @sqrt(simd.norm2Sq(col_j));
        r_rm[j * n + j] = norm;
        if (norm > 1e-15) {
            simd.scaleSlice(col_j, 1.0 / norm);
        }
    }

    // If n > m, project remaining columns into R
    if (n > m) {
        const tmp_col = alloc.alloc(f64, m) catch unreachable;
        defer alloc.free(tmp_col);
        for (k..n) |j| {
            for (0..m) |row| tmp_col[row] = a_rm[row * n + j];
            for (0..k) |i| {
                r_rm[i * n + j] = simd.dot(q_cm[i * ld ..][0..m], tmp_col);
            }
        }
    }

    for (0..m) |i| {
        for (0..k) |j| {
            q_rm[i * k + j] = q_cm[j * ld + i];
        }
    }
}

inline fn swapCols(mat: []f64, ld: usize, rows: usize, c1: usize, c2: usize) void {
    if (c1 == c2) return;
    const p = mat[c1 * ld ..][0..rows];
    const q = mat[c2 * ld ..][0..rows];
    for (0..rows) |i| {
        const tmp = p[i];
        p[i] = q[i];
        q[i] = tmp;
    }
}
