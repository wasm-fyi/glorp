const std = @import("std");

pub const KronError = error{
    SingularFactor,
    OutOfMemory,
};

/// In-place LU factorization with partial pivoting on row-major n x n matrix `mat`.
pub fn factorLU(n: usize, mat: []f64, piv: []usize) KronError!void {
    for (0..n) |i| piv[i] = i;

    for (0..n) |k| {
        var best_row = k;
        var max_v = @abs(mat[k * n + k]);
        for (k + 1..n) |i| {
            const v = @abs(mat[i * n + k]);
            if (v > max_v) {
                max_v = v;
                best_row = i;
            }
        }
        if (max_v < 1e-30) return error.SingularFactor;

        if (best_row != k) {
            const tmp_p = piv[k];
            piv[k] = piv[best_row];
            piv[best_row] = tmp_p;
            for (0..n) |j| {
                const tmp = mat[k * n + j];
                mat[k * n + j] = mat[best_row * n + j];
                mat[best_row * n + j] = tmp;
            }
        }

        const diag = mat[k * n + k];
        for (k + 1..n) |i| {
            const mult = mat[i * n + k] / diag;
            mat[i * n + k] = mult;
            for (k + 1..n) |j| {
                mat[i * n + j] -= mult * mat[k * n + j];
            }
        }
    }
}

/// Solves M * X = B in-place where `lu` (n x n) and `piv` (n) come from `factorLU`,
/// and `rhs` is row-major n x ncols.
pub fn solveLUColumns(n: usize, ncols: usize, lu: []const f64, piv: []const usize, rhs: []f64, tmp_perm: []f64) void {
    for (0..ncols) |col| {
        for (0..n) |i| {
            tmp_perm[i] = rhs[piv[i] * ncols + col];
        }
        // Forward substitution L * y = P * b
        for (0..n) |i| {
            var s = tmp_perm[i];
            for (0..i) |j| {
                s -= lu[i * n + j] * tmp_perm[j];
            }
            tmp_perm[i] = s;
        }
        // Backward substitution U * x = y
        var ii = n;
        while (ii > 0) {
            ii -= 1;
            var s = tmp_perm[ii];
            for (ii + 1..n) |j| {
                s -= lu[ii * n + j] * tmp_perm[j];
            }
            tmp_perm[ii] = s / lu[ii * n + ii];
        }
        for (0..n) |i| {
            rhs[i * ncols + col] = tmp_perm[i];
        }
    }
}

/// Solves factored Kronecker linear system (A kron B) * vec(X) = vec(C),
/// equivalently B * X * A^T = C, where A is m x m, B is n x n, and C, X are n x m.
pub fn solveKroneckerFactored(
    m: usize,
    n: usize,
    A_in: []const f64,
    B_in: []const f64,
    C_in: []const f64,
    X_out: []f64,
    alloc: std.mem.Allocator,
) KronError!void {
    const lu_a = try alloc.alloc(f64, m * m);
    const lu_b = try alloc.alloc(f64, n * n);
    const piv_a = try alloc.alloc(usize, m);
    const piv_b = try alloc.alloc(usize, n);
    const y_buf = try alloc.alloc(f64, n * m);
    const yt_buf = try alloc.alloc(f64, m * n);
    const tmp_vec = try alloc.alloc(f64, @max(m, n));

    @memcpy(lu_a, A_in);
    @memcpy(lu_b, B_in);
    @memcpy(y_buf, C_in);

    try factorLU(m, lu_a, piv_a);
    try factorLU(n, lu_b, piv_b);

    // Step 1: Solve B * Y = C (n x m)
    solveLUColumns(n, m, lu_b, piv_b, y_buf, tmp_vec);

    // Step 2: Transpose Y (n x m) -> Y^T (m x n)
    for (0..n) |i| {
        for (0..m) |j| {
            yt_buf[j * n + i] = y_buf[i * m + j];
        }
    }

    // Step 3: Solve A * X^T = Y^T (m x n)
    solveLUColumns(m, n, lu_a, piv_a, yt_buf, tmp_vec);

    // Step 4: Transpose X^T (m x n) -> X_out (n x m)
    for (0..m) |j| {
        for (0..n) |i| {
            X_out[i * m + j] = yt_buf[j * n + i];
        }
    }
}

/// Computes R = B * X * A^T = (A kron B) vec(X) without materializing (A kron B).
pub fn applyKronecker(
    m: usize,
    n: usize,
    A: []const f64,
    B: []const f64,
    X: []const f64,
    R_out: []f64,
    alloc: std.mem.Allocator,
) KronError!void {
    const bx = try alloc.alloc(f64, n * m);
    // BX = B * X (n x n times n x m)
    for (0..n) |i| {
        for (0..m) |j| {
            var s: f64 = 0.0;
            for (0..n) |k| {
                s += B[i * n + k] * X[k * m + j];
            }
            bx[i * m + j] = s;
        }
    }
    // R = BX * A^T (n x m times m x m)
    for (0..n) |i| {
        for (0..m) |j| {
            var s: f64 = 0.0;
            for (0..m) |k| {
                s += bx[i * m + k] * A[j * m + k];
            }
            R_out[i * m + j] = s;
        }
    }
}

/// Computes relative residual ||(A kron B)vec(X) - vec(C)||_2 / ||vec(C)||_2.
pub fn relativeResidual(
    m: usize,
    n: usize,
    A: []const f64,
    B: []const f64,
    X: []const f64,
    C: []const f64,
    alloc: std.mem.Allocator,
) KronError!f64 {
    const r = try alloc.alloc(f64, n * m);
    try applyKronecker(m, n, A, B, X, r, alloc);
    var num: f64 = 0.0;
    var den: f64 = 0.0;
    for (0..n * m) |idx| {
        const d = r[idx] - C[idx];
        num += d * d;
        den += C[idx] * C[idx];
    }
    return if (den == 0.0) @sqrt(num) else @sqrt(num / den);
}
