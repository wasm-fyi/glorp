const std = @import("std");

pub const MAX_N: usize = 64;
pub const MAX_M: usize = 96;
pub const MAX_KKT_N: usize = MAX_N + MAX_M;
pub const MAX_P_NNZ: usize = 512;
pub const MAX_A_NNZ: usize = 1024;
pub const MAX_KKT_NNZ: usize = 2048;
pub const MAX_L_NNZ: usize = 8192;

pub const CscMatrix = struct {
    m: usize,
    n: usize,
    p: []usize, // length n + 1
    i: []usize, // length nnz
    x: []f64, // length nnz

    pub fn nnz(self: *const CscMatrix) usize {
        return self.p[self.n];
    }
};

/// Compute y = A * x where A is general m x n CSC matrix.
pub fn matvec(A: *const CscMatrix, x: []const f64, y: []f64) void {
    @memset(y[0..A.m], 0.0);
    for (0..A.n) |col| {
        const xj = x[col];
        if (xj == 0.0) continue;
        const start = A.p[col];
        const end = A.p[col + 1];
        for (start..end) |idx| {
            y[A.i[idx]] += A.x[idx] * xj;
        }
    }
}

/// Compute y = A^T * x where A is general m x n CSC matrix.
pub fn matvecT(A: *const CscMatrix, x: []const f64, y: []f64) void {
    for (0..A.n) |col| {
        var acc: f64 = 0.0;
        const start = A.p[col];
        const end = A.p[col + 1];
        for (start..end) |idx| {
            acc += A.x[idx] * x[A.i[idx]];
        }
        y[col] = acc;
    }
}

/// Compute y = P * x where P is symmetric n x n stored in upper triangular CSC.
pub fn symMatvec(P: *const CscMatrix, x: []const f64, y: []f64) void {
    @memset(y[0..P.n], 0.0);
    for (0..P.n) |col| {
        const xj = x[col];
        const start = P.p[col];
        const end = P.p[col + 1];
        var diag_acc: f64 = 0.0;
        for (start..end) |idx| {
            const row = P.i[idx];
            const val = P.x[idx];
            if (row == col) {
                y[col] += val * xj;
            } else if (row < col) {
                y[row] += val * xj;
                diag_acc += val * x[row];
            }
        }
        y[col] += diag_acc;
    }
}

/// Compute 0.5 * x^T P x + q^T x
pub fn quadObjective(P: *const CscMatrix, q: []const f64, x: []const f64, tmp: []f64) f64 {
    symMatvec(P, x, tmp);
    var quad: f64 = 0.0;
    var lin: f64 = 0.0;
    const n = P.n;
    var k: usize = 0;
    while (k + 4 <= n) : (k += 4) {
        const vx: @Vector(4, f64) = x[k..][0..4].*;
        const vpx: @Vector(4, f64) = tmp[k..][0..4].*;
        const vq: @Vector(4, f64) = q[k..][0..4].*;
        quad += @reduce(.Add, vx * vpx);
        lin += @reduce(.Add, vx * vq);
    }
    while (k < n) : (k += 1) {
        quad += x[k] * tmp[k];
        lin += x[k] * q[k];
    }
    return 0.5 * quad + lin;
}

/// Assemble symmetric upper-triangular KKT matrix:
///   K = [ P + sigma * I,  A^T        ]
///       [ A,              -diag(1/rho) ]
/// Stored in upper-triangular CSC (size kkt_n = n + m).
/// Also records `p_diag_map[col]` and `rho_diag_idx[j]` for fast refactorization on rho adapt.
pub fn assembleKkt(
    P: *const CscMatrix,
    A: *const CscMatrix,
    sigma: f64,
    rho_vec: []const f64,
    K: *CscMatrix,
    rho_kkt_idx: []usize,
) void {
    const n = P.n;
    const m = A.m;
    const kkt_n = n + m;
    K.m = kkt_n;
    K.n = kkt_n;

    var nnz: usize = 0;
    K.p[0] = 0;

    // First n columns: upper part of P + sigma*I
    for (0..n) |col| {
        const start = P.p[col];
        const end = P.p[col + 1];
        var has_diag = false;
        for (start..end) |idx| {
            const row = P.i[idx];
            if (row <= col) {
                K.i[nnz] = row;
                K.x[nnz] = if (row == col) (P.x[idx] + sigma) else P.x[idx];
                if (row == col) has_diag = true;
                nnz += 1;
            }
        }
        if (!has_diag) {
            K.i[nnz] = col;
            K.x[nnz] = sigma;
            nnz += 1;
        }
        K.p[col + 1] = nnz;
    }

    // Next m columns: column (n + row_A) holds column `row_A` of A^T (i.e. row `row_A` of A), plus diagonal -1/rho[row_A].
    // Collect row counts of A first via counting in K.p[n+1..kkt_n+1]
    var row_counts: [MAX_M]usize = @splat(0);
    for (0..A.n) |col| {
        for (A.p[col]..A.p[col + 1]) |idx| {
            row_counts[A.i[idx]] += 1;
        }
    }

    var row_cursor: [MAX_M]usize = @splat(0);
    var cur = nnz;
    for (0..m) |r| {
        row_cursor[r] = cur;
        cur += row_counts[r] + 1; // +1 for diagonal -1/rho[r]
        K.p[n + r + 1] = cur;
    }

    // Fill A^T entries in sorted row order (since we scan col = 0..n-1)
    for (0..A.n) |col| {
        for (A.p[col]..A.p[col + 1]) |idx| {
            const r = A.i[idx];
            const pos = row_cursor[r];
            K.i[pos] = col;
            K.x[pos] = A.x[idx];
            row_cursor[r] = pos + 1;
        }
    }

    // Fill diagonal entries -1/rho[r] at row (n + r)
    for (0..m) |r| {
        const pos = row_cursor[r];
        K.i[pos] = n + r;
        K.x[pos] = -1.0 / rho_vec[r];
        rho_kkt_idx[r] = pos;
    }
}
