const std = @import("std");
const csc = @import("csc.zig");

/// QDLDL-style sparse symmetric quasi-definite LDL^T factorization & solver.
pub const QdldlWorkspace = struct {
    n: usize,
    etree: [csc.MAX_KKT_N]isize,
    lnz: [csc.MAX_KKT_N]usize,
    iwork: [csc.MAX_KKT_N * 3]usize,
    bwork: [csc.MAX_KKT_N]bool,
    fwork: [csc.MAX_KKT_N]f64,

    // Factor L (strictly lower triangular CSC) and diagonal D, D_inv
    lp: [csc.MAX_KKT_N + 1]usize,
    li: [csc.MAX_L_NNZ]usize,
    lx: [csc.MAX_L_NNZ]f64,
    d: [csc.MAX_KKT_N]f64,
    d_inv: [csc.MAX_KKT_N]f64,

    /// Symbolic elimination tree + column nonzero count analysis for upper-triangular CSC A.
    pub fn etreeAnalysis(self: *QdldlWorkspace, A: *const csc.CscMatrix) bool {
        const n = A.n;
        self.n = n;
        const work = self.iwork[0..n];
        @memset(self.lnz[0..n], 0);

        for (0..n) |k| {
            self.etree[k] = -1;
            work[k] = k;

            const start = A.p[k];
            const end = A.p[k + 1];
            if (start >= end) return false;

            for (start..end) |p| {
                var i = A.i[p];
                if (i >= k) break;
                while (work[i] != k) {
                    if (self.etree[i] == -1) {
                        self.etree[i] = @as(isize, @intCast(k));
                    }
                    self.lnz[i] += 1;
                    work[i] = k;
                    if (self.etree[i] == -1) break;
                    i = @as(usize, @intCast(self.etree[i]));
                }
            }
        }

        // Prefix sum Lnz -> Lp
        var sum: usize = 0;
        for (0..n) |k| {
            self.lp[k] = sum;
            sum += self.lnz[k];
        }
        self.lp[n] = sum;
        return sum <= csc.MAX_L_NNZ;
    }

    /// Numeric LDL^T factorization of upper-triangular CSC A using precomputed etree/Lp.
    pub fn factorize(self: *QdldlWorkspace, A: *const csc.CscMatrix, n_primal: usize) bool {
        const n = self.n;
        const y_idx = self.iwork[0..n];
        const elim_delta = self.iwork[n .. 2 * n];
        const l_next = self.iwork[2 * n .. 3 * n];

        @memset(self.bwork[0..n], false);
        @memset(self.fwork[0..n], 0.0);
        @memcpy(l_next, self.lp[0..n]);

        for (0..n) |k| {
            var nnz_y: usize = 0;
            self.bwork[k] = true;
            var d_val: f64 = 0.0;

            const a_start = A.p[k];
            const a_end = A.p[k + 1];
            for (a_start..a_end) |p| {
                const bidx = A.i[p];
                const bval = A.x[p];
                if (bidx == k) {
                    d_val = bval;
                    break;
                }
                if (bidx > k) break;

                self.fwork[bidx] = bval;
                var next_idx = bidx;
                if (!self.bwork[next_idx]) {
                    var nnz_e: usize = 0;
                    while (!self.bwork[next_idx]) {
                        elim_delta[nnz_e] = next_idx;
                        nnz_e += 1;
                        self.bwork[next_idx] = true;
                        const parent = self.etree[next_idx];
                        if (parent < 0) break;
                        next_idx = @as(usize, @intCast(parent));
                    }
                    // Append elimination path
                    for (0..nnz_e) |e_i| {
                        y_idx[nnz_y] = elim_delta[e_i];
                        nnz_y += 1;
                    }
                }
            }

            // Sort y_idx ascending so L forward-substitution processes c' < c before c
            if (nnz_y > 1) {
                for (1..nnz_y) |a| {
                    const key = y_idx[a];
                    var b = a;
                    while (b > 0 and y_idx[b - 1] > key) {
                        y_idx[b] = y_idx[b - 1];
                        b -= 1;
                    }
                    y_idx[b] = key;
                }
            }

            // Up-looking triangular solve for column k of L and D[k]
            for (0..nnz_y) |idx_pos| {
                const c = y_idx[idx_pos];
                const y_c = self.fwork[c];
                const l_start = self.lp[c];
                const l_end = l_next[c];
                for (l_start..l_end) |p| {
                    self.fwork[self.li[p]] -= self.lx[p] * y_c;
                }
                const l_val = y_c * self.d_inv[c];
                const ins = l_next[c];
                self.li[ins] = k;
                self.lx[ins] = l_val;
                l_next[c] = ins + 1;
                d_val -= y_c * l_val;

                self.fwork[c] = 0.0;
                self.bwork[c] = false;
            }

            self.fwork[k] = 0.0;
            self.bwork[k] = false;

            // Regularize tiny pivots cleanly matching OSQP quasi-definite convention
            if (@abs(d_val) < 1e-12) {
                d_val = if (k < n_primal) 1e-9 else -1e-9;
            }
            self.d[k] = d_val;
            self.d_inv[k] = 1.0 / d_val;
        }
        return true;
    }

    /// In-place solve: x = (L D L^T)^{-1} x
    pub fn solve(self: *const QdldlWorkspace, x: []f64) void {
        const n = self.n;
        // Forward solve L y = x
        for (0..n) |i| {
            const xi = x[i];
            if (xi == 0.0) continue;
            for (self.lp[i]..self.lp[i + 1]) |p| {
                x[self.li[p]] -= self.lx[p] * xi;
            }
        }
        // Diagonal scale D^{-1} with SIMD
        var k: usize = 0;
        while (k + 4 <= n) : (k += 4) {
            const vx: @Vector(4, f64) = x[k..][0..4].*;
            const vd: @Vector(4, f64) = self.d_inv[k..][0..4].*;
            x[k..][0..4].* = vx * vd;
        }
        while (k < n) : (k += 1) {
            x[k] *= self.d_inv[k];
        }
        // Backward solve L^T x = z
        var i = n;
        while (i > 0) {
            i -= 1;
            var val = x[i];
            for (self.lp[i]..self.lp[i + 1]) |p| {
                val -= self.lx[p] * x[self.li[p]];
            }
            x[i] = val;
        }
    }
};
