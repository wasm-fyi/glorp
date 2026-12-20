const std = @import("std");
const mat = @import("matrix.zig");
const DenseMatrix = mat.DenseMatrix;

pub const RookLuStats = struct {
    growth_factor: f64,
    rook_hops: u32,
    rank: usize,
    min_pivot: f64,
    max_pivot: f64,
    fact_residual: f64,
};

pub const RookLuFactor = struct {
    n: usize,
    lu: DenseMatrix,
    row_perm: []usize,
    col_perm: []usize,
    stats: RookLuStats,

    pub fn init(allocator: std.mem.Allocator, n: usize) !RookLuFactor {
        const lu = try DenseMatrix.alloc(allocator, n);
        const row_perm = try allocator.alloc(usize, n);
        const col_perm = try allocator.alloc(usize, n);
        return .{
            .n = n,
            .lu = lu,
            .row_perm = row_perm,
            .col_perm = col_perm,
            .stats = .{
                .growth_factor = 1.0,
                .rook_hops = 0,
                .rank = n,
                .min_pivot = 0.0,
                .max_pivot = 0.0,
                .fact_residual = 0.0,
            },
        };
    }

    fn swapRows(self: *RookLuFactor, r1: usize, r2: usize) void {
        if (r1 == r2) return;
        const n = self.n;
        var j: usize = 0;
        while (j < n) : (j += 1) {
            const tmp = self.lu.get(r1, j);
            self.lu.set(r1, j, self.lu.get(r2, j));
            self.lu.set(r2, j, tmp);
        }
        const tp = self.row_perm[r1];
        self.row_perm[r1] = self.row_perm[r2];
        self.row_perm[r2] = tp;
    }

    fn swapCols(self: *RookLuFactor, c1: usize, c2: usize) void {
        if (c1 == c2) return;
        const n = self.n;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const tmp = self.lu.get(i, c1);
            self.lu.set(i, c1, self.lu.get(i, c2));
            self.lu.set(i, c2, tmp);
        }
        const tp = self.col_perm[c1];
        self.col_perm[c1] = self.col_perm[c2];
        self.col_perm[c2] = tp;
    }

    pub fn factorize(self: *RookLuFactor, src: DenseMatrix, pivot_tol: f64, max_hops_per_step: u32) void {
        const n = self.n;
        self.lu.copyFrom(src);
        var idx: usize = 0;
        while (idx < n) : (idx += 1) {
            self.row_perm[idx] = idx;
            self.col_perm[idx] = idx;
        }

        const orig_max = src.maxAbs();
        var max_u_abs: f64 = orig_max;
        var total_hops: u32 = 0;
        var num_rank: usize = n;
        var min_piv: f64 = std.math.inf(f64);
        var max_piv: f64 = 0.0;

        var k: usize = 0;
        while (k < n) : (k += 1) {
            // Bounded rook search in trailing submatrix [k..n, k..n]
            var pr: usize = k;
            var pc: usize = k;

            // Initial column scan on col k
            var col_best_val: f64 = -1.0;
            var i: usize = k;
            while (i < n) : (i += 1) {
                const av = @abs(self.lu.get(i, pc));
                if (av > col_best_val) {
                    col_best_val = av;
                    pr = i;
                }
            }

            // If column k is identically zero, search other columns for a nonzero seed
            if (col_best_val <= pivot_tol) {
                var cj: usize = k + 1;
                while (cj < n) : (cj += 1) {
                    i = k;
                    while (i < n) : (i += 1) {
                        const av = @abs(self.lu.get(i, cj));
                        if (av > col_best_val) {
                            col_best_val = av;
                            pr = i;
                            pc = cj;
                        }
                    }
                }
            }

            var hop: u32 = 0;
            var search_row = true;
            var cur_val = @abs(self.lu.get(pr, pc));

            while (hop < max_hops_per_step) {
                hop += 1;
                total_hops += 1;

                if (search_row) {
                    var best_c = pc;
                    var best_v = cur_val;
                    var j: usize = k;
                    while (j < n) : (j += 1) {
                        const av = @abs(self.lu.get(pr, j));
                        if (av > best_v) {
                            best_v = av;
                            best_c = j;
                        }
                    }
                    if (best_c == pc) {
                        // Also verify column dominance if first step
                        if (hop > 1) break;
                    } else {
                        pc = best_c;
                        cur_val = best_v;
                    }
                    search_row = false;
                } else {
                    var best_r = pr;
                    var best_v = cur_val;
                    var ii: usize = k;
                    while (ii < n) : (ii += 1) {
                        const av = @abs(self.lu.get(ii, pc));
                        if (av > best_v) {
                            best_v = av;
                            best_r = ii;
                        }
                    }
                    if (best_r == pr) {
                        break;
                    }
                    pr = best_r;
                    cur_val = best_v;
                    search_row = true;
                }
            }

            self.swapRows(k, pr);
            self.swapCols(k, pc);

            const piv = self.lu.get(k, k);
            const apiv = @abs(piv);
            if (apiv < min_piv) min_piv = apiv;
            if (apiv > max_piv) max_piv = apiv;
            if (apiv > max_u_abs) max_u_abs = apiv;

            if (apiv <= pivot_tol) {
                num_rank = k;
                break;
            }

            const inv_piv = 1.0 / piv;
            var ii: usize = k + 1;
            while (ii < n) : (ii += 1) {
                const factor = self.lu.get(ii, k) * inv_piv;
                self.lu.set(ii, k, factor);
                var jj: usize = k + 1;
                while (jj < n) : (jj += 1) {
                    const updated = self.lu.get(ii, jj) - factor * self.lu.get(k, jj);
                    self.lu.set(ii, jj, updated);
                    const au = @abs(updated);
                    if (au > max_u_abs) max_u_abs = au;
                }
            }
        }

        if (min_piv == std.math.inf(f64)) min_piv = 0.0;
        const growth = if (orig_max > 0.0) max_u_abs / orig_max else 1.0;

        self.stats = .{
            .growth_factor = growth,
            .rook_hops = total_hops,
            .rank = num_rank,
            .min_pivot = min_piv,
            .max_pivot = max_piv,
            .fact_residual = self.computeFactorizationResidual(src),
        };
    }

    pub fn computeFactorizationResidual(self: RookLuFactor, orig: DenseMatrix) f64 {
        const n = self.n;
        var sq_err: f64 = 0.0;
        var sq_ref: f64 = 0.0;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const ri = self.row_perm[i];
            var j: usize = 0;
            while (j < n) : (j += 1) {
                const cj = self.col_perm[j];
                const paq = orig.get(ri, cj);
                sq_ref += paq * paq;

                const k_max = @min(i, j);
                var lu_ij: f64 = 0.0;
                var k: usize = 0;
                while (k <= k_max) : (k += 1) {
                    const l_ik: f64 = if (i == k) 1.0 else self.lu.get(i, k);
                    const u_kj: f64 = self.lu.get(k, j);
                    lu_ij += l_ik * u_kj;
                }
                const diff = paq - lu_ij;
                sq_err += diff * diff;
            }
        }
        const denom = std.math.sqrt(sq_ref);
        return if (denom > 0.0) std.math.sqrt(sq_err) / denom else std.math.sqrt(sq_err);
    }

    pub fn solve(self: RookLuFactor, b: []const f64, x: []f64, work: []f64) void {
        const n = self.n;
        // work = P * b
        var i: usize = 0;
        while (i < n) : (i += 1) {
            work[i] = b[self.row_perm[i]];
        }

        // Forward substitution: L * y = work
        i = 0;
        while (i < n) : (i += 1) {
            var sum = work[i];
            var j: usize = 0;
            while (j < i) : (j += 1) {
                sum -= self.lu.get(i, j) * work[j];
            }
            work[i] = sum;
        }

        // Back substitution: U * z = work (regularize tiny zero pivots safely)
        var ii: usize = n;
        while (ii > 0) {
            ii -= 1;
            var sum = work[ii];
            var j: usize = ii + 1;
            while (j < n) : (j += 1) {
                sum -= self.lu.get(ii, j) * work[j];
            }
            const diag = self.lu.get(ii, ii);
            work[ii] = if (@abs(diag) > 1.0e-15) sum / diag else 0.0;
        }

        // Apply column permutation: x[col_perm[i]] = work[i]
        i = 0;
        while (i < n) : (i += 1) {
            x[self.col_perm[i]] = work[i];
        }
    }

    pub fn solveWithRefinement(
        self: RookLuFactor,
        orig: DenseMatrix,
        b: []const f64,
        x: []f64,
        ax: []f64,
        res: []f64,
        dx: []f64,
        work: []f64,
    ) f64 {
        const n = self.n;
        self.solve(b, x, work);

        var iter: usize = 0;
        while (iter < 2) : (iter += 1) {
            orig.matVec(x, ax);
            var i: usize = 0;
            while (i < n) : (i += 1) {
                res[i] = b[i] - ax[i];
            }
            self.solve(res, dx, work);
            i = 0;
            while (i < n) : (i += 1) {
                x[i] += dx[i];
            }
        }

        orig.matVec(x, ax);
        var max_res: f64 = 0.0;
        var b_norm: f64 = 0.0;
        var i: usize = 0;
        while (i < n) : (i += 1) {
            const r = @abs(b[i] - ax[i]);
            if (r > max_res) max_res = r;
            const ab = @abs(b[i]);
            if (ab > b_norm) b_norm = ab;
        }
        return if (b_norm > 0.0) max_res / b_norm else max_res;
    }
};
