const std = @import("std");
const model = @import("model.zig");

pub const MAX_VARS = model.MAX_VARS;
pub const MAX_ROWS = model.MAX_TOTAL_ROWS;
pub const MAX_COLS = MAX_VARS + MAX_ROWS;

pub const INF: f64 = 1e20;
pub const FEAS_TOL: f64 = 1e-7;
pub const DUAL_TOL: f64 = 1e-7;
pub const PIVOT_TOL: f64 = 1e-8;

pub const VarStatus = enum(u8) {
    basic = 0,
    at_lower = 1,
    at_upper = 2,
};

pub const LpResult = enum(u8) {
    optimal = 0,
    infeasible = 1,
    iter_limit = 2,
    numerical = 3,
};

/// Relaxed-SIMD accelerated row elimination: dst[0..len] += scale * src[0..len]
/// Uses @Vector(4, f64) + @mulAdd which lowers to Wasm 3.0 f64x2.relaxed_madd!
pub inline fn simdAxpy(dst: []f64, scale: f64, src: []const f64, len: usize) void {
    const V = @Vector(4, f64);
    const vs: V = @splat(scale);
    var j: usize = 0;
    while (j + 4 <= len) : (j += 4) {
        const vd: V = dst[j..][0..4].*;
        const vx: V = src[j..][0..4].*;
        dst[j..][0..4].* = @mulAdd(V, vs, vx, vd);
    }
    while (j < len) : (j += 1) {
        dst[j] = @mulAdd(f64, scale, src[j], dst[j]);
    }
}

/// Relaxed-SIMD dot product of two f64 slices
pub inline fn simdDot(a: []const f64, b: []const f64, len: usize) f64 {
    const V = @Vector(4, f64);
    var acc: V = @splat(0.0);
    var j: usize = 0;
    while (j + 4 <= len) : (j += 4) {
        const va: V = a[j..][0..4].*;
        const vb: V = b[j..][0..4].*;
        acc = @mulAdd(V, va, vb, acc);
    }
    var sum: f64 = @reduce(.Add, acc);
    while (j < len) : (j += 1) {
        sum = @mulAdd(f64, a[j], b[j], sum);
    }
    return sum;
}

/// Bounded-Variable Full Simplex Tableau supporting:
///   - Direct Dual Simplex warm-start from finite bounds
///   - Dynamic cutting-plane row additions (Gomory GMI / MIR / Cover cuts)
///   - Branching bound updates (x_j <= floor or x_j >= ceil)
///   - Exact original-space row tracking for sound cut conversion
pub const Tableau = struct {
    n_struct: usize,
    n_rows: usize,
    n_cols: usize,

    /// Variable bounds for all n_cols (structurals 0..n_struct-1, slacks n_struct..n_cols-1)
    lb: [MAX_COLS]f64,
    ub: [MAX_COLS]f64,
    status: [MAX_COLS]VarStatus,

    /// Basis indices and current values of basic variables
    basis: [MAX_ROWS]usize,
    bval: [MAX_ROWS]f64,

    /// Reduced cost row & current objective value
    rc: [MAX_COLS]f64,
    obj: f64,

    /// Full simplex tableau rows: row[i][0..n_cols]
    /// Satisfies: x_{basis[i]} + sum_{j nonbasic} row[i][j] * x_j = const
    rows: [MAX_ROWS][MAX_COLS]f64,

    /// Original-space definitions of every constraint row i (both initial rows and added cuts):
    ///   sum_{k=0..n_struct-1} orig_a[i][k] * x_k + s_i = orig_b[i]
    /// Needed to convert tableau-space Gomory cuts back into exact original x-space!
    orig_a: [MAX_ROWS][MAX_VARS]f64,
    orig_b: [MAX_ROWS]f64,

    /// Cut-row metadata (0 for original problem rows, >0 for cut round age)
    is_cut: [MAX_ROWS]bool,
    total_pivots: u64,

    pub fn initFromProblem(self: *Tableau, prob: *const model.MipProblem) void {
        self.n_struct = prob.n_vars;
        self.n_rows = prob.n_rows;
        self.n_cols = prob.n_vars + prob.n_rows;
        self.total_pivots = 0;

        // Initialize structural variables at dual-feasible bound!
        // Since all structural bounds [lb, ub] are finite, setting at_lower when c >= 0
        // and at_upper when c < 0 immediately yields a 100% dual-feasible basis!
        self.obj = 0.0;
        var x_init: [MAX_VARS]f64 = @splat(0.0);
        for (0..prob.n_vars) |j| {
            self.lb[j] = prob.lb[j];
            self.ub[j] = prob.ub[j];
            self.rc[j] = prob.c[j];
            if (prob.c[j] >= 0.0) {
                self.status[j] = .at_lower;
                x_init[j] = prob.lb[j];
            } else {
                self.status[j] = .at_upper;
                x_init[j] = prob.ub[j];
            }
            self.obj += prob.c[j] * x_init[j];
        }

        // Initialize slack variables as basic with identity columns
        for (0..prob.n_rows) |i| {
            const s_col = prob.n_vars + i;
            self.lb[s_col] = 0.0;
            self.ub[s_col] = INF;
            self.rc[s_col] = 0.0;
            self.status[s_col] = .basic;
            self.basis[i] = s_col;
            self.is_cut[i] = false;

            @memset(self.rows[i][0..self.n_cols], 0.0);
            var ax: f64 = 0.0;
            for (0..prob.n_vars) |j| {
                const aij = prob.a[i][j];
                self.rows[i][j] = aij;
                self.orig_a[i][j] = aij;
                ax += aij * x_init[j];
            }
            self.rows[i][s_col] = 1.0;
            self.orig_b[i] = prob.b[i];
            self.bval[i] = prob.b[i] - ax;
        }
    }

    pub fn cloneInto(self: *const Tableau, dst: *Tableau) void {
        dst.* = self.*;
    }

    pub fn getPrimalSolution(self: *const Tableau, out_x: []f64) void {
        for (0..self.n_struct) |j| {
            out_x[j] = switch (self.status[j]) {
                .at_lower => self.lb[j],
                .at_upper => self.ub[j],
                .basic => 0.0,
            };
        }
        for (0..self.n_rows) |i| {
            const b = self.basis[i];
            if (b < self.n_struct) {
                out_x[b] = self.bval[i];
            }
        }
    }

    /// Tighten bound of structural variable v:
    ///   if is_upper: ub[v] = min(ub[v], bound)
    ///   else:        lb[v] = max(lb[v], bound)
    /// Preserves 100% dual feasibility! Returns false if bounds become empty.
    pub fn tightenBound(self: *Tableau, v: usize, bound: f64, is_upper: bool) bool {
        if (is_upper) {
            if (bound < self.lb[v] - FEAS_TOL) return false;
            if (bound >= self.ub[v] - 1e-12) return true;
            const old_ub = self.ub[v];
            self.ub[v] = bound;
            if (self.status[v] == .at_upper) {
                const delta = bound - old_ub;
                for (0..self.n_rows) |i| {
                    self.bval[i] -= self.rows[i][v] * delta;
                }
                self.obj += self.rc[v] * delta;
            }
        } else {
            if (bound > self.ub[v] + FEAS_TOL) return false;
            if (bound <= self.lb[v] + 1e-12) return true;
            const old_lb = self.lb[v];
            self.lb[v] = bound;
            if (self.status[v] == .at_lower) {
                const delta = bound - old_lb;
                for (0..self.n_rows) |i| {
                    self.bval[i] -= self.rows[i][v] * delta;
                }
                self.obj += self.rc[v] * delta;
            }
        }
        return true;
    }

    /// Append a cutting plane alpha^T x <= beta directly to the optimal tableau.
    /// Preserves 100% dual feasibility for immediate Dual Simplex re-optimization!
    pub fn addCutRow(self: *Tableau, alpha: []const f64, beta: f64) bool {
        if (self.n_rows >= MAX_ROWS or self.n_cols >= MAX_COLS) return false;

        const r = self.n_rows;
        const s_col = self.n_cols;

        // Zero out new slack column in all existing rows
        for (0..r) |i| {
            self.rows[i][s_col] = 0.0;
        }

        // Compute current primal x to get exact initial slack value beta - alpha^T x
        var x_cur: [MAX_VARS]f64 = @splat(0.0);
        self.getPrimalSolution(x_cur[0..self.n_struct]);
        const slack_val = beta - simdDot(alpha, x_cur[0..self.n_struct], self.n_struct);

        self.lb[s_col] = 0.0;
        self.ub[s_col] = INF;
        self.rc[s_col] = 0.0;
        self.status[s_col] = .basic;
        self.basis[r] = s_col;
        self.bval[r] = slack_val;
        self.is_cut[r] = true;

        @memset(self.rows[r][0 .. s_col + 1], 0.0);
        for (0..self.n_struct) |j| {
            self.rows[r][j] = alpha[j];
            self.orig_a[r][j] = alpha[j];
        }
        self.rows[r][s_col] = 1.0;
        self.orig_b[r] = beta;

        self.n_rows += 1;
        self.n_cols += 1;

        // Eliminate all existing basic variables from the newly added row r
        for (0..r) |i| {
            const b = self.basis[i];
            const coeff = self.rows[r][b];
            if (@abs(coeff) > 1e-13) {
                simdAxpy(self.rows[r][0..self.n_cols], -coeff, self.rows[i][0..self.n_cols], self.n_cols);
                self.rows[r][b] = 0.0;
            }
        }
        return true;
    }

    /// Perform one bounded Dual Simplex pivot: row `p` leaves, column `q` enters.
    inline fn pivot(self: *Tableau, p: usize, q: usize, leave_to_ub: bool) void {
        const bp = self.basis[p];
        const target_bp = if (leave_to_ub) self.ub[bp] else self.lb[bp];
        const piv = self.rows[p][q];
        const inv_piv = 1.0 / piv;

        const xq_old = if (self.status[q] == .at_lower) self.lb[q] else self.ub[q];
        const delta_xq = (self.bval[p] - target_bp) * inv_piv;

        // Normalize pivot row p
        const V = @Vector(4, f64);
        const vinv: V = @splat(inv_piv);
        var j: usize = 0;
        while (j + 4 <= self.n_cols) : (j += 4) {
            const vr: V = self.rows[p][j..][0..4].*;
            self.rows[p][j..][0..4].* = vr * vinv;
        }
        while (j < self.n_cols) : (j += 1) {
            self.rows[p][j] *= inv_piv;
        }
        self.rows[p][q] = 1.0;

        // Eliminate column q from all other rows i != p using relaxed-SIMD AXPY
        for (0..self.n_rows) |i| {
            if (i == p) continue;
            const mult = self.rows[i][q];
            if (@abs(mult) <= 1e-14) {
                self.rows[i][q] = 0.0;
                continue;
            }
            self.bval[i] = @mulAdd(f64, -mult, delta_xq, self.bval[i]);
            simdAxpy(self.rows[i][0..self.n_cols], -mult, self.rows[p][0..self.n_cols], self.n_cols);
            self.rows[i][q] = 0.0;
        }

        // Update objective & reduced cost row
        const rc_q = self.rc[q];
        self.obj = @mulAdd(f64, rc_q, delta_xq, self.obj);
        if (@abs(rc_q) > 1e-15) {
            simdAxpy(self.rc[0..self.n_cols], -rc_q, self.rows[p][0..self.n_cols], self.n_cols);
        }
        self.rc[q] = 0.0;

        // Update basis & statuses
        self.bval[p] = xq_old + delta_xq;
        self.basis[p] = q;
        self.status[q] = .basic;
        self.status[bp] = if (leave_to_ub) .at_upper else .at_lower;

        // Clamp tiny dual-feasibility drift on non-basics
        if (self.status[bp] == .at_lower and self.rc[bp] < 0.0 and self.rc[bp] > -1e-11) {
            self.rc[bp] = 0.0;
        } else if (self.status[bp] == .at_upper and self.rc[bp] > 0.0 and self.rc[bp] < 1e-11) {
            self.rc[bp] = 0.0;
        }
        self.total_pivots += 1;
    }

    /// Bounded Dual Simplex Solver with Harris two-pass dual ratio test + cutoff pruning!
    /// If `obj_cutoff` is provided and dual bound exceeds `obj_cutoff - 1e-6`, prunes immediately!
    pub fn solveDual(self: *Tableau, max_iters: usize, obj_cutoff: f64) LpResult {
        var iter: usize = 0;
        while (iter < max_iters) : (iter += 1) {
            // Early bound cutoff pruning (valid because dual simplex objective increases monotonically!)
            if (self.obj >= obj_cutoff - 1e-6) {
                return .infeasible;
            }

            // Step 1: Select leaving row with largest primal bound violation (Dantzig/steepest row)
            var best_p: ?usize = null;
            var best_viol: f64 = FEAS_TOL;
            var leave_to_ub: bool = false;

            for (0..self.n_rows) |i| {
                const b = self.basis[i];
                const xi = self.bval[i];
                if (xi < self.lb[b] - best_viol) {
                    best_viol = self.lb[b] - xi;
                    best_p = i;
                    leave_to_ub = false;
                } else if (xi > self.ub[b] + best_viol) {
                    best_viol = xi - self.ub[b];
                    best_p = i;
                    leave_to_ub = true;
                }
            }

            const p = best_p orelse return .optimal;
            const leave_sign: f64 = if (leave_to_ub) -1.0 else 1.0;

            // Step 2: Harris Two-Pass Dual Ratio Test
            // Pass 1: Find relaxed minimum dual ratio theta_max
            var theta_max: f64 = INF;
            for (0..self.n_cols) |j| {
                const st = self.status[j];
                if (st == .basic) continue;
                const d_j = -leave_sign * self.rows[p][j];
                if (st == .at_lower and d_j > PIVOT_TOL) {
                    const r = (self.rc[j] + DUAL_TOL) / d_j;
                    if (r < theta_max) theta_max = r;
                } else if (st == .at_upper and d_j < -PIVOT_TOL) {
                    const r = (-self.rc[j] + DUAL_TOL) / (-d_j);
                    if (r < theta_max) theta_max = r;
                }
            }

            if (theta_max >= INF * 0.5) {
                return .infeasible;
            }

            // Pass 2: Pick eligible column with exact ratio <= theta_max maximizing |T[p, j]|
            var best_q: ?usize = null;
            var best_piv_mag: f64 = 0.0;
            for (0..self.n_cols) |j| {
                const st = self.status[j];
                if (st == .basic) continue;
                const d_j = -leave_sign * self.rows[p][j];
                if (st == .at_lower and d_j > PIVOT_TOL) {
                    const r = self.rc[j] / d_j;
                    if (r <= theta_max and d_j > best_piv_mag) {
                        best_piv_mag = d_j;
                        best_q = j;
                    }
                } else if (st == .at_upper and d_j < -PIVOT_TOL) {
                    const r = (-self.rc[j]) / (-d_j);
                    if (r <= theta_max and (-d_j) > best_piv_mag) {
                        best_piv_mag = -d_j;
                        best_q = j;
                    }
                }
            }

            const q = best_q orelse return .infeasible;
            if (@abs(self.rows[p][q]) < PIVOT_TOL * 0.1) {
                return .numerical;
            }

            self.pivot(p, q, leave_to_ub);
        }
        return .iter_limit;
    }
};
