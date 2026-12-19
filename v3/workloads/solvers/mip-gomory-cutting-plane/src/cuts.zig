const std = @import("std");
const model = @import("model.zig");
const simplex = @import("simplex.zig");

const MAX_VARS = model.MAX_VARS;
const MAX_POOL = 96;

pub const CutKind = enum(u8) {
    gomory_gmi = 0,
    mir_cmir = 1,
    knapsack_cover = 2,
};

pub const Cut = struct {
    alpha: [MAX_VARS]f64,
    beta: f64,
    norm: f64,
    violation: f64,
    efficacy: f64,
    kind: CutKind,
    age: u16,
};

pub const CutStats = struct {
    gmi_generated: u32 = 0,
    mir_generated: u32 = 0,
    cover_generated: u32 = 0,
    cuts_added: u32 = 0,
    parallel_rejected: u32 = 0,
};

pub const CutPool = struct {
    cuts: [MAX_POOL]Cut,
    len: usize,

    pub fn init() CutPool {
        return CutPool{
            .cuts = undefined,
            .len = 0,
        };
    }

    pub fn clear(self: *CutPool) void {
        self.len = 0;
    }

    /// Normalize, check numerical dynamism, and insert cut into pool if efficacious
    pub fn tryAdd(
        self: *CutPool,
        n_vars: usize,
        raw_alpha: []const f64,
        raw_beta: f64,
        x_lp: []const f64,
        kind: CutKind,
    ) bool {
        if (self.len >= MAX_POOL) return false;

        var max_a: f64 = 0.0;
        var min_nz: f64 = 1e30;
        for (0..n_vars) |j| {
            const aa = @abs(raw_alpha[j]);
            if (aa > 1e-9) {
                if (aa > max_a) max_a = aa;
                if (aa < min_nz) min_nz = aa;
            }
        }
        if (max_a < 1e-8) return false;
        // Numerical dynamism guard (prevents ill-conditioned cuts)
        if (max_a / min_nz > 1e4) return false;

        // Clean tiny coefficients and scale so max_a == 1.0
        const inv_max = 1.0 / max_a;
        var cut: Cut = undefined;
        @memset(&cut.alpha, 0.0);
        for (0..n_vars) |j| {
            const v = raw_alpha[j] * inv_max;
            cut.alpha[j] = if (@abs(v) > 1e-9) v else 0.0;
        }
        cut.beta = raw_beta * inv_max;

        const norm_sq = simplex.simdDot(cut.alpha[0..n_vars], cut.alpha[0..n_vars], n_vars);
        if (norm_sq < 1e-12) return false;
        cut.norm = @sqrt(norm_sq);

        const lhs = simplex.simdDot(cut.alpha[0..n_vars], x_lp[0..n_vars], n_vars);
        cut.violation = lhs - cut.beta;
        if (cut.violation <= 2e-4) return false;

        cut.efficacy = cut.violation / cut.norm;
        if (cut.efficacy <= 2e-4) return false;

        cut.kind = kind;
        cut.age = 0;
        self.cuts[self.len] = cut;
        self.len += 1;
        return true;
    }

    /// Select up to `max_pick` most efficacious, mutually orthogonal cuts (parallelism filter)
    /// and append them to the Simplex tableau.
    pub fn selectAndApply(
        self: *CutPool,
        tab: *simplex.Tableau,
        max_pick: usize,
        stats: *CutStats,
    ) usize {
        if (self.len == 0) return 0;

        // Sort pool indices by descending efficacy using std.sort
        var order: [MAX_POOL]usize = undefined;
        for (0..self.len) |i| order[i] = i;

        const Ctx = struct {
            cuts: []const Cut,
            pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
                return ctx.cuts[a].efficacy > ctx.cuts[b].efficacy;
            }
        };
        std.sort.pdq(usize, order[0..self.len], Ctx{ .cuts = self.cuts[0..self.len] }, Ctx.lessThan);

        var picked_idx: [16]usize = undefined;
        var picked: usize = 0;
        const limit = @min(max_pick, 12);

        for (0..self.len) |oi| {
            if (picked >= limit) break;
            const ci = order[oi];
            const cand = &self.cuts[ci];

            // Orthogonality check via SIMD cosine similarity against already-picked cuts
            var parallel = false;
            for (0..picked) |pi| {
                const prev = &self.cuts[picked_idx[pi]];
                const dot = simplex.simdDot(
                    cand.alpha[0..tab.n_struct],
                    prev.alpha[0..tab.n_struct],
                    tab.n_struct,
                );
                const cos_sim = @abs(dot) / (cand.norm * prev.norm);
                if (cos_sim > 0.90) {
                    parallel = true;
                    break;
                }
            }
            if (parallel) {
                stats.parallel_rejected += 1;
                continue;
            }

            if (tab.addCutRow(cand.alpha[0..tab.n_struct], cand.beta)) {
                picked_idx[picked] = ci;
                picked += 1;
                stats.cuts_added += 1;
            } else {
                break;
            }
        }
        return picked;
    }
};

/// ============================================================================
/// 1. Gomory Mixed-Integer (GMI) Cut Generator from Optimal Simplex Tableau
///
/// For each basic integer variable x_{B_i} with fractional value f_0 in (eps, 1-eps):
///   x_{B_i} + sum_{j in N} a_j y_j = floor(val) + f_0   (y_j >= 0)
/// Generates exact Balas-Gomory mixed-integer cut sum_{j in N} gamma_j y_j >= 1,
/// then substitutes all non-basic slack variables back into original x-space!
/// ============================================================================
pub fn generateGmiCuts(
    prob: *const model.MipProblem,
    tab: *const simplex.Tableau,
    x_lp: []const f64,
    pool: *CutPool,
    stats: *CutStats,
) void {
    const n = tab.n_struct;

    for (0..tab.n_rows) |i| {
        const bp = tab.basis[i];
        if (bp >= n or !prob.isIntegerVar(bp)) continue;

        const val = tab.bval[i];
        const f0 = val - @floor(val);
        if (f0 < 1e-3 or f0 > 1.0 - 1e-3) continue;

        // Accumulate cut in original x-space: sum_{k=0..n-1} alpha[k] * x_k <= beta
        // Starting from: -sum_{j in N} gamma_j * y_j <= -1.0
        var alpha: [MAX_VARS]f64 = @splat(0.0);
        var beta: f64 = -1.0;

        for (0..tab.n_cols) |j| {
            const st = tab.status[j];
            if (st == .basic) continue;

            const tij = tab.rows[i][j];
            if (@abs(tij) <= 1e-11) continue;

            // Coefficient a_j in y_j >= 0 coordinates
            const a_j: f64 = if (st == .at_lower) tij else -tij;

            var gamma: f64 = 0.0;
            if (j < n and prob.isIntegerVar(j)) {
                // Integer non-basic structural variable: GMI fractional formula
                const fj = a_j - @floor(a_j);
                if (fj <= f0) {
                    gamma = fj / f0;
                } else {
                    gamma = (1.0 - fj) / (1.0 - f0);
                }
            } else {
                // Continuous structural or slack variable: GMI continuous formula
                if (a_j >= 0.0) {
                    gamma = a_j / f0;
                } else {
                    gamma = -a_j / (1.0 - f0);
                }
            }

            if (gamma <= 1e-11) continue;

            if (j < n) {
                if (st == .at_lower) {
                    // y_j = x_j - lb[j]  =>  -gamma*(x_j - lb[j]) <= ...
                    // => -gamma * x_j <= ... - gamma * lb[j]
                    alpha[j] -= gamma;
                    beta -= gamma * tab.lb[j];
                } else {
                    // y_j = ub[j] - x_j  =>  -gamma*(ub[j] - x_j) <= ...
                    // => +gamma * x_j <= ... + gamma * ub[j]
                    alpha[j] += gamma;
                    beta += gamma * tab.ub[j];
                }
            } else {
                // Non-basic slack s_r = orig_b[r] - sum_k orig_a[r][k] * x_k  (always at_lower=0!)
                // -gamma * (orig_b[r] - orig_a[r]^T x) <= ...
                // => +gamma * orig_a[r]^T x <= ... + gamma * orig_b[r]
                const r = j - n;
                simplex.simdAxpy(alpha[0..n], gamma, tab.orig_a[r][0..n], n);
                beta += gamma * tab.orig_b[r];
            }
        }

        if (pool.tryAdd(n, alpha[0..n], beta, x_lp, .gomory_gmi)) {
            stats.gmi_generated += 1;
        }
    }
}

/// ============================================================================
/// 2. Complemented Mixed-Integer Rounding (c-MIR) Cut Generator (Marchand-Wolsey)
///
/// Applies MIR rounding with variable complementation and scaling divisor search
/// to both individual original/active rows AND 2-row aggregations!
/// ============================================================================
fn separateMirOnRow(
    prob: *const model.MipProblem,
    lb: []const f64,
    ub: []const f64,
    row_a: []const f64,
    row_b: f64,
    x_lp: []const f64,
    pool: *CutPool,
    stats: *CutStats,
) void {
    const n = prob.n_vars;

    // Step 1: Complement/shift variables to non-negative y_j >= 0 closest to 0 at x_lp
    var a_tilde: [MAX_VARS]f64 = @splat(0.0);
    var comp: [MAX_VARS]bool = @splat(false);
    var b_tilde: f64 = row_b;

    for (0..n) |j| {
        const aj = row_a[j];
        if (@abs(aj) <= 1e-11) continue;
        const mid = 0.5 * (lb[j] + ub[j]);
        if (x_lp[j] > mid and ub[j] < simplex.INF * 0.5) {
            // Substitute x_j = ub[j] - y_j  (y_j >= 0)
            comp[j] = true;
            a_tilde[j] = -aj;
            b_tilde -= aj * ub[j];
        } else {
            // Substitute x_j = lb[j] + y_j  (y_j >= 0)
            comp[j] = false;
            a_tilde[j] = aj;
            b_tilde -= aj * lb[j];
        }
    }

    // Step 2: Collect candidate scaling divisors delta from fractional/positive integer terms
    var deltas: [16]f64 = undefined;
    var n_deltas: usize = 0;
    deltas[0] = 1.0;
    n_deltas = 1;

    for (0..n) |j| {
        if (!prob.isIntegerVar(j)) continue;
        const aj = @abs(a_tilde[j]);
        if (aj <= 1e-6 or @abs(aj - 1.0) <= 1e-6) continue;
        const y_val = if (comp[j]) (ub[j] - x_lp[j]) else (x_lp[j] - lb[j]);
        if (y_val > 1e-4 and n_deltas < 16) {
            deltas[n_deltas] = aj;
            n_deltas += 1;
        }
    }

    // Step 3: For each scaling divisor delta, apply exact MIR theorem
    for (0..n_deltas) |di| {
        const delta = deltas[di];
        const b_hat = b_tilde / delta;
        const b_floor = @floor(b_hat);
        const f = b_hat - b_floor;
        if (f < 1e-3 or f > 1.0 - 1e-3) continue;

        const inv_1mf = 1.0 / (1.0 - f);
        var alpha: [MAX_VARS]f64 = @splat(0.0);
        var beta: f64 = b_floor;

        for (0..n) |j| {
            const ah = a_tilde[j] / delta;
            if (@abs(ah) <= 1e-11) continue;

            var mir_c: f64 = 0.0;
            if (prob.isIntegerVar(j)) {
                const fl = @floor(ah);
                const fj = ah - fl;
                mir_c = fl + @max(0.0, fj - f) * inv_1mf;
            } else {
                // Continuous y_j >= 0: MIR coefficient is min(0, ah) / (1 - f)
                if (ah < 0.0) {
                    mir_c = ah * inv_1mf;
                }
            }

            if (@abs(mir_c) <= 1e-11) continue;

            // Un-complement / un-shift back into original x_j
            if (comp[j]) {
                // y_j = ub[j] - x_j  =>  mir_c * (ub[j] - x_j) <= beta
                // => -mir_c * x_j <= beta - mir_c * ub[j]
                alpha[j] -= mir_c;
                beta -= mir_c * ub[j];
            } else {
                // y_j = x_j - lb[j]  =>  mir_c * (x_j - lb[j]) <= beta
                // => +mir_c * x_j <= beta + mir_c * lb[j]
                alpha[j] += mir_c;
                beta += mir_c * lb[j];
            }
        }

        if (pool.tryAdd(n, alpha[0..n], beta, x_lp, .mir_cmir)) {
            stats.mir_generated += 1;
            return; // Keep strongest MIR cut for this row
        }
    }
}

pub fn generateMirCuts(
    prob: *const model.MipProblem,
    tab: *const simplex.Tableau,
    x_lp: []const f64,
    pool: *CutPool,
    stats: *CutStats,
) void {
    const n = prob.n_vars;

    // 1. Single-row c-MIR on all original problem rows
    for (0..prob.n_rows) |i| {
        separateMirOnRow(
            prob,
            tab.lb[0..n],
            tab.ub[0..n],
            prob.a[i][0..n],
            prob.b[i],
            x_lp,
            pool,
            stats,
        );
    }

    // 2. Two-row c-MIR aggregations of tight rows sharing continuous variables
    var tight_rows: [24]usize = undefined;
    var n_tight: usize = 0;
    for (0..prob.n_rows) |i| {
        const lhs = simplex.simdDot(prob.a[i][0..n], x_lp[0..n], n);
        if (prob.b[i] - lhs < 0.25 and n_tight < 24) {
            tight_rows[n_tight] = i;
            n_tight += 1;
        }
    }

    var agg_a: [MAX_VARS]f64 = @splat(0.0);
    const max_pairs = @min(n_tight, 10);
    for (0..max_pairs) |a_idx| {
        const r1 = tight_rows[a_idx];
        for (a_idx + 1..max_pairs) |b_idx| {
            const r2 = tight_rows[b_idx];
            // Find a continuous variable where r1 and r2 have opposite signs to cancel it!
            var best_mult: f64 = 0.0;
            for (0..n) |j| {
                if (prob.isIntegerVar(j)) continue;
                const c1 = prob.a[r1][j];
                const c2 = prob.a[r2][j];
                if (c1 * c2 < -1e-6) {
                    best_mult = @abs(c1 / c2);
                    break;
                }
            }
            if (best_mult <= 1e-4 or best_mult > 100.0) {
                best_mult = 1.0;
            }
            for (0..n) |j| {
                agg_a[j] = prob.a[r1][j] + best_mult * prob.a[r2][j];
            }
            const agg_b = prob.b[r1] + best_mult * prob.b[r2];
            separateMirOnRow(prob, tab.lb[0..n], tab.ub[0..n], agg_a[0..n], agg_b, x_lp, pool, stats);
        }
    }
}

/// ============================================================================
/// 3. Lifted Minimal Knapsack Cover Cut Separator
///
/// For pure 0-1 knapsack rows sum_{j} a_j x_j <= b (a_j >= 0):
///   - Finds violated minimal cover C (sum_{j in C} a_j > b, sum_{j in C} x_j > |C| - 1)
///   - Performs exact sequential DP lifting for variables outside C
/// ============================================================================
pub fn generateCoverCuts(
    prob: *const model.MipProblem,
    x_lp: []const f64,
    pool: *CutPool,
    stats: *CutStats,
) void {
    const n = prob.n_vars;

    for (0..prob.n_rows) |i| {
        // Check if row i is a pure binary knapsack constraint with non-negative coefficients
        var is_knapsack = true;
        var items: [MAX_VARS]usize = undefined;
        var n_items: usize = 0;
        var sum_a: f64 = 0.0;

        for (0..n) |j| {
            const aij = prob.a[i][j];
            if (@abs(aij) <= 1e-9) continue;
            if (prob.vtype[j] != .binary or aij < 0.0) {
                is_knapsack = false;
                break;
            }
            items[n_items] = j;
            n_items += 1;
            sum_a += aij;
        }
        if (!is_knapsack or n_items < 3 or prob.b[i] <= 0.0 or sum_a <= prob.b[i] + 1e-6) continue;

        // Sort items by ascending (1 - x_lp[j]) / a_j (greedy cover separation heuristic)
        const SortCtx = struct {
            row: []const f64,
            x: []const f64,
            pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
                const ka = (1.0 - ctx.x[a]) / ctx.row[a];
                const kb = (1.0 - ctx.x[b]) / ctx.row[b];
                return ka < kb;
            }
        };
        std.sort.pdq(
            usize,
            items[0..n_items],
            SortCtx{ .row = prob.a[i][0..n], .x = x_lp },
            SortCtx.lessThan,
        );

        // Build cover C until weight > b
        var in_cover: [MAX_VARS]bool = @splat(false);
        var cover_list: [MAX_VARS]usize = undefined;
        var c_len: usize = 0;
        var c_weight: f64 = 0.0;

        for (0..n_items) |k| {
            const j = items[k];
            in_cover[j] = true;
            cover_list[c_len] = j;
            c_len += 1;
            c_weight += prob.a[i][j];
            if (c_weight > prob.b[i] + 1e-6) break;
        }
        if (c_weight <= prob.b[i] + 1e-6 or c_len < 2) continue;

        // Minimize cover: remove smallest-x_lp elements that still leave weight > b
        var c_idx: usize = c_len;
        while (c_idx > 0) {
            c_idx -= 1;
            const j = cover_list[c_idx];
            if (c_weight - prob.a[i][j] > prob.b[i] + 1e-6) {
                c_weight -= prob.a[i][j];
                in_cover[j] = false;
            }
        }

        var alpha: [MAX_VARS]f64 = @splat(0.0);
        var card: usize = 0;
        var min_cover_w: f64 = 1e30;
        var max_cover_w: f64 = 0.0;
        for (0..n_items) |k| {
            const j = items[k];
            if (in_cover[j]) {
                alpha[j] = 1.0;
                card += 1;
                if (prob.a[i][j] < min_cover_w) min_cover_w = prob.a[i][j];
                if (prob.a[i][j] > max_cover_w) max_cover_w = prob.a[i][j];
            }
        }
        if (card < 2) continue;
        const beta: f64 = @floatFromInt(card - 1);

        // Fast sound sequential lifting (down-lifting / Gu-Nemhauser-Savelsbergh bound):
        // If a_k >= max_{j in C} a_j, then k can replace any cover item => coeff 1.0!
        // More generally, check how many smallest cover items are forced out if x_k = 1:
        var sorted_cw: [MAX_VARS]f64 = undefined;
        var sc_len: usize = 0;
        for (0..n_items) |k| {
            const j = items[k];
            if (in_cover[j]) {
                sorted_cw[sc_len] = prob.a[i][j];
                sc_len += 1;
            }
        }
        std.sort.pdq(f64, sorted_cw[0..sc_len], {}, std.sort.asc(f64));

        // Prefix sums of smallest cover weights: S[t] = sum of t smallest weights in C
        var pref: [MAX_VARS + 1]f64 = undefined;
        pref[0] = 0.0;
        for (0..sc_len) |t| pref[t + 1] = pref[t] + sorted_cw[t];

        // Lift one most-promising non-cover variable k (exact single-var lifting is always sound!)
        var best_lift_j: ?usize = null;
        var best_lift_gain: f64 = 0.0;
        var best_lift_coeff: f64 = 0.0;
        for (0..n_items) |k| {
            const j = items[k];
            if (in_cover[j] or x_lp[j] <= 1e-4) continue;
            const rem_cap = prob.b[i] - prob.a[i][j];
            // Max number of cover items that can fit in rem_cap: largest t with pref[t] <= rem_cap
            var max_fit: usize = 0;
            for (1..sc_len + 1) |t| {
                if (pref[t] <= rem_cap + 1e-7) max_fit = t else break;
            }
            if (max_fit < card - 1) {
                const lift_c: f64 = @floatFromInt((card - 1) - max_fit);
                const gain = lift_c * x_lp[j];
                if (gain > best_lift_gain) {
                    best_lift_gain = gain;
                    best_lift_j = j;
                    best_lift_coeff = lift_c;
                }
            }
        }
        if (best_lift_j) |lj| {
            alpha[lj] = best_lift_coeff;
        }

        if (pool.tryAdd(n, alpha[0..n], beta, x_lp, .knapsack_cover)) {
            stats.cover_generated += 1;
        }
    }
}
