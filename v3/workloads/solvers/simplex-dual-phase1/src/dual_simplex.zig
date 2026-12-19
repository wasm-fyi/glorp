const std = @import("std");
const lp_model = @import("lp_model.zig");

const INF_BOUND = lp_model.INF_BOUND;
const TOL_FEAS: f64 = 1.0e-7;
const TOL_DUAL: f64 = 1.0e-7;
const TOL_PIVOT: f64 = 1.0e-11;

pub const SolveStatus = enum(u8) {
    optimal = 0,
    primal_infeasible = 1,
    dual_infeasible = 2,
    iteration_limit = 3,
};

pub const NonBasicState = enum(u8) {
    basic = 0,
    at_lower = 1,
    at_upper = 2,
    fixed = 3,
    free_zero = 4,
};

pub const SolveResult = struct {
    status: SolveStatus,
    primal_obj: f64,
    dual_obj: f64,
    x: []f64,
    y: []f64,
    phase1_pivots: u32,
    phase2_pivots: u32,
    bound_flips: u32,
    refactorizations: u32,
};

/// Vectorized dot product using @Vector(2, f64) SIMD
fn simdDot(a: []const f64, b: []const f64) f64 {
    var acc: @Vector(2, f64) = .{ 0.0, 0.0 };
    var i: usize = 0;
    while (i + 2 <= a.len) : (i += 2) {
        const va: @Vector(2, f64) = a[i..][0..2].*;
        const vb: @Vector(2, f64) = b[i..][0..2].*;
        acc += va * vb;
    }
    var sum = acc[0] + acc[1];
    while (i < a.len) : (i += 1) {
        sum += a[i] * b[i];
    }
    return sum;
}

/// Invert m x m basis matrix A_B directly via Gauss-Jordan with partial pivoting.
/// Returns false if basis is singular.
fn invertBasis(m: usize, a_col: []const f64, basis: []const usize, b_inv: []f64, work: []f64) bool {
    // Load A_B into work [m x m] row-major, b_inv = I_m
    for (0..m) |r| {
        for (0..m) |c| {
            work[r * m + c] = a_col[basis[c] * m + r];
            b_inv[r * m + c] = if (r == c) 1.0 else 0.0;
        }
    }

    for (0..m) |col| {
        var piv = col;
        var best = @abs(work[col * m + col]);
        for (col + 1..m) |r| {
            const v = @abs(work[r * m + col]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1.0e-12) return false;
        if (piv != col) {
            for (0..m) |k| {
                const tw = work[col * m + k];
                work[col * m + k] = work[piv * m + k];
                work[piv * m + k] = tw;

                const tb = b_inv[col * m + k];
                b_inv[col * m + k] = b_inv[piv * m + k];
                b_inv[piv * m + k] = tb;
            }
        }
        const inv = 1.0 / work[col * m + col];
        for (0..m) |k| {
            work[col * m + k] *= inv;
            b_inv[col * m + k] *= inv;
        }
        for (0..m) |r| {
            if (r == col) continue;
            const factor = work[r * m + col];
            if (factor == 0.0) continue;
            work[r * m + col] = 0.0;
            for (col + 1..m) |k| {
                work[r * m + k] -= factor * work[col * m + k];
            }
            for (0..m) |k| {
                b_inv[r * m + k] -= factor * b_inv[col * m + k];
            }
        }
    }
    return true;
}

const Breakpoint = struct {
    col: usize,
    theta: f64,
    h: f64,
};

const EngineState = struct {
    alloc: std.mem.Allocator,
    lp: *const lp_model.LpInstance,
    basis: []usize,
    status: []NonBasicState,
    b_inv: []f64,
    inv_work: []f64,
    y: []f64,
    d: []f64,
    x: []f64,
    beta: []f64,
    rho: []f64,
    tau: []f64,
    alpha_row: []f64,
    aq: []f64,
    bps: []Breakpoint,
    pivots_since_refact: u32,
    refactorizations: u32,
    bound_flips: u32,
};

fn refactorizeBasis(st: *EngineState, cur_c: []const f64, cur_b: []const f64, cur_lb: []const f64, cur_ub: []const f64) bool {
    const m = st.lp.m;
    const n = st.lp.n;
    if (!invertBasis(m, st.lp.a_col, st.basis, st.b_inv, st.inv_work)) {
        return false;
    }
    st.pivots_since_refact = 0;
    st.refactorizations += 1;

    // Recompute dual multipliers y = B^{-T} c_B = sum_i c_{B_i} * row_i(B^{-1})
    @memset(st.y, 0.0);
    for (0..m) |i| {
        const ci = cur_c[st.basis[i]];
        if (ci == 0.0) continue;
        for (0..m) |k| {
            st.y[k] += ci * st.b_inv[i * m + k];
        }
    }

    // Recompute reduced costs d_j = c_j - y^T A_j and exact steepest-edge weights beta_i = ||row_i(B^{-1})||^2
    for (0..n) |j| {
        if (st.status[j] == .basic) {
            st.d[j] = 0.0;
        } else {
            const col_j = st.lp.a_col[j * m ..][0..m];
            st.d[j] = cur_c[j] - simdDot(st.y, col_j);
        }
    }

    for (0..m) |i| {
        const row_i = st.b_inv[i * m ..][0..m];
        const w = simdDot(row_i, row_i);
        st.beta[i] = if (w < 1.0e-12) 1.0e-12 else w;
    }

    recomputePrimalBasic(st, cur_b, cur_lb, cur_ub);
    return true;
}

fn recomputePrimalBasic(st: *EngineState, cur_b: []const f64, cur_lb: []const f64, cur_ub: []const f64) void {
    const m = st.lp.m;
    const n = st.lp.n;
    // Set nonbasic x_j according to status & compute rhs = b - sum_{j in N} A_j x_j
    var rhs = st.inv_work[0..m];
    @memcpy(rhs, cur_b);

    for (0..n) |j| {
        switch (st.status[j]) {
            .basic => {},
            .at_lower, .fixed => {
                st.x[j] = cur_lb[j];
                if (st.x[j] != 0.0) {
                    for (0..m) |r| rhs[r] -= st.lp.a_col[j * m + r] * st.x[j];
                }
            },
            .at_upper => {
                st.x[j] = cur_ub[j];
                if (st.x[j] != 0.0) {
                    for (0..m) |r| rhs[r] -= st.lp.a_col[j * m + r] * st.x[j];
                }
            },
            .free_zero => {
                st.x[j] = 0.0;
            },
        }
    }

    for (0..m) |i| {
        const row_i = st.b_inv[i * m ..][0..m];
        st.x[st.basis[i]] = simdDot(row_i, rhs);
    }
}

fn setNonbasicFromDual(st: *EngineState, cur_lb: []const f64, cur_ub: []const f64) bool {
    for (0..st.lp.n) |j| {
        if (st.status[j] == .basic) continue;
        const lb_j = cur_lb[j];
        const ub_j = cur_ub[j];
        if (lb_j == ub_j) {
            st.status[j] = .fixed;
        } else if (st.d[j] > TOL_DUAL) {
            if (lb_j <= -INF_BOUND) return false;
            st.status[j] = .at_lower;
        } else if (st.d[j] < -TOL_DUAL) {
            if (ub_j >= INF_BOUND) return false;
            st.status[j] = .at_upper;
        } else {
            if (lb_j > -INF_BOUND) {
                st.status[j] = .at_lower;
            } else if (ub_j < INF_BOUND) {
                st.status[j] = .at_upper;
            } else {
                st.status[j] = .free_zero;
            }
        }
    }
    return true;
}

const DualPhaseCtx = struct {
    st: *EngineState,
    cur_c: []const f64,
    cur_b: []const f64,
    cur_lb: []const f64,
    cur_ub: []const f64,
    pivots: u32,
    max_pivots: u32,
};

/// Tail-recursive Dual Simplex pivot loop with steepest-edge pricing & long-step bound flipping
fn dualSimplexPivotTail(ctx: *DualPhaseCtx) SolveStatus {
    const st = ctx.st;
    const m = st.lp.m;
    const n = st.lp.n;

    if (ctx.pivots >= ctx.max_pivots) return .iteration_limit;

    // 1. Steepest-edge dual pricing: pick leaving basic row r maximizing (Delta_i^2 / beta_i)
    var best_r: ?usize = null;
    var best_score: f64 = 0.0;
    var leave_sign: f64 = 0.0; // -1 if x < lb (need increase), +1 if x > ub (need decrease)
    var leave_viol: f64 = 0.0;

    for (0..m) |i| {
        const bi = st.basis[i];
        const xv = st.x[bi];
        const lb_i = ctx.cur_lb[bi];
        const ub_i = ctx.cur_ub[bi];
        var viol: f64 = 0.0;
        var sgn: f64 = 0.0;
        if (lb_i > -INF_BOUND and xv < lb_i - TOL_FEAS) {
            viol = lb_i - xv;
            sgn = -1.0;
        } else if (ub_i < INF_BOUND and xv > ub_i + TOL_FEAS) {
            viol = xv - ub_i;
            sgn = 1.0;
        }
        if (viol > 0.0) {
            const b_wt = if (st.beta[i] > 1.0e-12) st.beta[i] else 1.0e-12;
            const score = (viol * viol) / b_wt;
            if (score > best_score) {
                best_score = score;
                best_r = i;
                leave_sign = sgn;
                leave_viol = viol;
            }
        }
    }

    const r = best_r orelse return .optimal;

    // 2. BTRAN: rho = row r of B^{-1}, and pivot row alpha_j = rho^T A_j
    @memcpy(st.rho, st.b_inv[r * m ..][0..m]);
    var n_bp: usize = 0;

    for (0..n) |j| {
        if (st.status[j] == .basic or st.status[j] == .fixed) {
            st.alpha_row[j] = 0.0;
            continue;
        }
        const col_j = st.lp.a_col[j * m ..][0..m];
        const aj = simdDot(st.rho, col_j);
        st.alpha_row[j] = aj;
        const h = leave_sign * aj;

        if (st.status[j] == .at_lower and h > TOL_PIVOT) {
            const theta = @max(0.0, st.d[j] / h);
            st.bps[n_bp] = .{ .col = j, .theta = theta, .h = h };
            n_bp += 1;
        } else if (st.status[j] == .at_upper and h < -TOL_PIVOT) {
            const theta = @max(0.0, st.d[j] / h);
            st.bps[n_bp] = .{ .col = j, .theta = theta, .h = h };
            n_bp += 1;
        } else if (st.status[j] == .free_zero and @abs(h) > TOL_PIVOT) {
            st.bps[n_bp] = .{ .col = j, .theta = 0.0, .h = h };
            n_bp += 1;
        }
    }

    if (n_bp == 0) {
        // Primal infeasible (unbounded dual ray)!
        return .primal_infeasible;
    }

    // 3. Long-step Bound-Flipping Ratio Test (BFRT): sort breakpoints by theta ascending
    std.mem.sort(Breakpoint, st.bps[0..n_bp], {}, struct {
        pub fn less(_: void, a: Breakpoint, b: Breakpoint) bool {
            if (a.theta != b.theta) return a.theta < b.theta;
            return a.col < b.col;
        }
    }.less);

    var slope = leave_viol;
    var enter_idx: usize = n_bp - 1;
    for (0..n_bp) |bi| {
        const bp = st.bps[bi];
        const col = bp.col;
        const lb_c = ctx.cur_lb[col];
        const ub_c = ctx.cur_ub[col];
        if (lb_c <= -INF_BOUND or ub_c >= INF_BOUND) {
            // One-sided / unbounded variable cannot flip -> must enter basis!
            enter_idx = bi;
            break;
        }
        const span = ub_c - lb_c;
        const delta_slope = @abs(bp.h) * span;
        if (slope - delta_slope <= TOL_FEAS) {
            enter_idx = bi;
            break;
        }
        slope -= delta_slope;
    }

    const enter_bp = st.bps[enter_idx];
    const q = enter_bp.col;
    const theta_step = enter_bp.theta;
    const pivot_val = st.alpha_row[q];
    if (@abs(pivot_val) < 1.0e-11) {
        if (!refactorizeBasis(st, ctx.cur_c, ctx.cur_b, ctx.cur_lb, ctx.cur_ub)) {
            return .primal_infeasible;
        }
        ctx.pivots += 1;
        return @call(.always_tail, dualSimplexPivotTail, .{ctx});
    }

    // 4. Flip all bounded nonbasic variables preceding enter_idx!
    for (0..enter_idx) |bi| {
        const fcol = st.bps[bi].col;
        st.status[fcol] = if (st.status[fcol] == .at_lower) .at_upper else .at_lower;
        st.bound_flips += 1;
    }

    // 5. Update dual multipliers y and reduced costs d
    const signed_theta = leave_sign * theta_step;
    for (0..m) |k| {
        st.y[k] += signed_theta * st.rho[k];
    }
    for (0..n) |j| {
        if (st.status[j] != .basic and st.status[j] != .fixed) {
            st.d[j] -= signed_theta * st.alpha_row[j];
        }
    }
    // Leaving basic variable moves to the bound it violated
    const leave_col = st.basis[r];
    st.d[leave_col] = -signed_theta;
    if (ctx.cur_lb[leave_col] == ctx.cur_ub[leave_col]) {
        st.status[leave_col] = .fixed;
    } else if (leave_sign < 0.0) {
        st.status[leave_col] = .at_lower;
    } else {
        st.status[leave_col] = .at_upper;
    }

    // Entering variable q becomes basic in row r
    st.basis[r] = q;
    st.status[q] = .basic;
    st.d[q] = 0.0;

    // 6. FTRAN aq = B^{-1} A_q and tau = B^{-1} rho for steepest-edge update & Sherman-Morrison B^{-1} update
    const col_q = st.lp.a_col[q * m ..][0..m];
    for (0..m) |i| {
        const row_i = st.b_inv[i * m ..][0..m];
        st.aq[i] = simdDot(row_i, col_q);
        st.tau[i] = simdDot(row_i, st.rho);
    }

    const aq_r = st.aq[r];
    if (@abs(aq_r) < 1.0e-10) {
        if (!refactorizeBasis(st, ctx.cur_c, ctx.cur_b, ctx.cur_lb, ctx.cur_ub)) {
            return .primal_infeasible;
        }
        ctx.pivots += 1;
        return @call(.always_tail, dualSimplexPivotTail, .{ctx});
    }

    // Steepest-edge dual weight update (Forrest-Goldfarb)
    const beta_r = st.beta[r];
    const inv_aq_r = 1.0 / aq_r;
    st.beta[r] = @max(1.0e-12, beta_r * inv_aq_r * inv_aq_r);
    for (0..m) |i| {
        if (i == r) continue;
        const ratio = st.aq[i] * inv_aq_r;
        const upd = st.beta[i] - 2.0 * ratio * st.tau[i] + ratio * ratio * beta_r;
        st.beta[i] = if (upd < 1.0e-12) 1.0e-12 else upd;
    }

    // Sherman-Morrison rank-1 update of B_inv
    for (0..m) |k| {
        st.b_inv[r * m + k] *= inv_aq_r;
    }
    for (0..m) |i| {
        if (i == r) continue;
        const factor = st.aq[i];
        if (factor == 0.0) continue;
        for (0..m) |k| {
            st.b_inv[i * m + k] -= factor * st.b_inv[r * m + k];
        }
    }

    recomputePrimalBasic(st, ctx.cur_b, ctx.cur_lb, ctx.cur_ub);

    st.pivots_since_refact += 1;
    ctx.pivots += 1;
    if (st.pivots_since_refact >= 36) {
        if (!refactorizeBasis(st, ctx.cur_c, ctx.cur_b, ctx.cur_lb, ctx.cur_ub)) {
            return .primal_infeasible;
        }
    }

    return @call(.always_tail, dualSimplexPivotTail, .{ctx});
}

pub fn solveTwoPhaseDualSimplex(alloc: std.mem.Allocator, lp: *const lp_model.LpInstance) !SolveResult {
    const m = lp.m;
    const n = lp.n;

    var st = EngineState{
        .alloc = alloc,
        .lp = lp,
        .basis = try alloc.alloc(usize, m),
        .status = try alloc.alloc(NonBasicState, n),
        .b_inv = try alloc.alloc(f64, m * m),
        .inv_work = try alloc.alloc(f64, m * m),
        .y = try alloc.alloc(f64, m),
        .d = try alloc.alloc(f64, n),
        .x = try alloc.alloc(f64, n),
        .beta = try alloc.alloc(f64, m),
        .rho = try alloc.alloc(f64, m),
        .tau = try alloc.alloc(f64, m),
        .alpha_row = try alloc.alloc(f64, n),
        .aq = try alloc.alloc(f64, m),
        .bps = try alloc.alloc(Breakpoint, n),
        .pivots_since_refact = 0,
        .refactorizations = 0,
        .bound_flips = 0,
    };

    @memcpy(st.basis, lp.init_basis);
    @memset(st.status, .at_lower);
    for (st.basis) |bi| st.status[bi] = .basic;

    if (!refactorizeBasis(&st, lp.c, lp.b, lp.lb, lp.ub)) {
        // Fallback to last m columns if provided init_basis was singular
        @memset(st.status, .at_lower);
        for (0..m) |i| {
            st.basis[i] = n - m + i;
            st.status[st.basis[i]] = .basic;
        }
        if (!refactorizeBasis(&st, lp.c, lp.b, lp.lb, lp.ub)) @trap();
    }

    var p1_pivots: u32 = 0;

    // Check if initial basis is already dual-feasible for original bounds [lb, ub]
    if (!setNonbasicFromDual(&st, lp.lb, lp.ub)) {
        // Dual Phase I: clamp unbounded dual-infeasible variables to [-1, 0] or [0, 1],
        // fix all other variables to [0, 0], with rhs b' = 0.
        const b_p1 = try alloc.alloc(f64, m);
        const lb_p1 = try alloc.alloc(f64, n);
        const ub_p1 = try alloc.alloc(f64, n);
        @memset(b_p1, 0.0);
        @memset(lb_p1, 0.0);
        @memset(ub_p1, 0.0);

        for (0..n) |j| {
            if (st.status[j] == .basic) continue;
            if (st.d[j] < -TOL_DUAL and lp.ub[j] >= INF_BOUND) {
                lb_p1[j] = 0.0;
                ub_p1[j] = 1.0;
                st.status[j] = .at_upper;
            } else if (st.d[j] > TOL_DUAL and lp.lb[j] <= -INF_BOUND) {
                lb_p1[j] = -1.0;
                ub_p1[j] = 0.0;
                st.status[j] = .at_lower;
            } else if (st.d[j] < -TOL_DUAL) {
                // Bounded variable can sit at its dual-feasible upper bound in Phase II, fix in Phase I
                st.status[j] = .fixed;
            } else {
                st.status[j] = .fixed;
            }
        }
        recomputePrimalBasic(&st, b_p1, lb_p1, ub_p1);

        var p1_ctx = DualPhaseCtx{
            .st = &st,
            .cur_c = lp.c,
            .cur_b = b_p1,
            .cur_lb = lb_p1,
            .cur_ub = ub_p1,
            .pivots = 0,
            .max_pivots = 2500,
        };
        const p1_stat = dualSimplexPivotTail(&p1_ctx);
        p1_pivots = p1_ctx.pivots;

        if (p1_stat != .optimal) {
            return .{
                .status = .dual_infeasible,
                .primal_obj = 0.0,
                .dual_obj = 0.0,
                .x = st.x,
                .y = st.y,
                .phase1_pivots = p1_pivots,
                .phase2_pivots = 0,
                .bound_flips = st.bound_flips,
                .refactorizations = st.refactorizations,
            };
        }

        // Check if Phase I achieved zero auxiliary objective / dual feasibility on original bounds
        if (!setNonbasicFromDual(&st, lp.lb, lp.ub)) {
            return .{
                .status = .dual_infeasible,
                .primal_obj = 0.0,
                .dual_obj = 0.0,
                .x = st.x,
                .y = st.y,
                .phase1_pivots = p1_pivots,
                .phase2_pivots = 0,
                .bound_flips = st.bound_flips,
                .refactorizations = st.refactorizations,
            };
        }
    }

    // Dual Phase II: solve with original bounds [lb, ub] and rhs b
    if (!refactorizeBasis(&st, lp.c, lp.b, lp.lb, lp.ub)) @trap();
    if (!setNonbasicFromDual(&st, lp.lb, lp.ub)) @trap();
    recomputePrimalBasic(&st, lp.b, lp.lb, lp.ub);

    var p2_ctx = DualPhaseCtx{
        .st = &st,
        .cur_c = lp.c,
        .cur_b = lp.b,
        .cur_lb = lp.lb,
        .cur_ub = lp.ub,
        .pivots = 0,
        .max_pivots = 4000,
    };
    const p2_stat = dualSimplexPivotTail(&p2_ctx);

    var dual_obj = simdDot(st.y, lp.b);
    for (0..n) |j| {
        if (st.status[j] == .at_lower or st.status[j] == .fixed) {
            if (lp.lb[j] > -INF_BOUND) dual_obj += st.d[j] * lp.lb[j];
        } else if (st.status[j] == .at_upper) {
            if (lp.ub[j] < INF_BOUND) dual_obj += st.d[j] * lp.ub[j];
        }
    }

    return .{
        .status = p2_stat,
        .primal_obj = lp.objective(st.x),
        .dual_obj = dual_obj,
        .x = st.x,
        .y = st.y,
        .phase1_pivots = p1_pivots,
        .phase2_pivots = p2_ctx.pivots,
        .bound_flips = st.bound_flips,
        .refactorizations = st.refactorizations,
    };
}
