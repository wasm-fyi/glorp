const std = @import("std");

pub const INF_BOUND: f64 = 1.0e20;

pub const LpInstance = struct {
    m: usize,
    n: usize,
    /// Column-major A[col * m + row] for fast column access & dot products
    a_col: []f64,
    b: []f64,
    c: []f64,
    lb: []f64,
    ub: []f64,
    /// Optional initial basis indices [0..m-1] (if empty, uses last m slack columns)
    init_basis: []usize,

    pub fn verifyFeasible(self: *const LpInstance, x: []const f64, tol: f64) bool {
        if (x.len != self.n) return false;
        for (0..self.n) |j| {
            if (!std.math.isFinite(x[j])) return false;
            if (self.lb[j] > -INF_BOUND and x[j] < self.lb[j] - tol) return false;
            if (self.ub[j] < INF_BOUND and x[j] > self.ub[j] + tol) return false;
        }
        for (0..self.m) |i| {
            var row_sum: f64 = 0.0;
            for (0..self.n) |j| {
                row_sum += self.a_col[j * self.m + i] * x[j];
            }
            if (@abs(row_sum - self.b[i]) > tol) return false;
        }
        return true;
    }

    pub fn objective(self: *const LpInstance, x: []const f64) f64 {
        var sum: f64 = 0.0;
        for (0..self.n) |j| sum += self.c[j] * x[j];
        return sum;
    }
};

fn splitmix64(state: *u64) u64 {
    state.* +%= 0x9e3779b97f4a7c15;
    var z = state.*;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn randInt(rng: *u64, lo: i64, hi: i64) i64 {
    const span: u64 = @intCast(hi - lo + 1);
    return lo + @as(i64, @intCast(splitmix64(rng) % span));
}

fn allocLp(alloc: std.mem.Allocator, m: usize, n: usize) !LpInstance {
    const a_col = try alloc.alloc(f64, m * n);
    const b = try alloc.alloc(f64, m);
    const c = try alloc.alloc(f64, n);
    const lb = try alloc.alloc(f64, n);
    const ub = try alloc.alloc(f64, n);
    const init_basis = try alloc.alloc(usize, m);
    @memset(a_col, 0.0);
    @memset(b, 0.0);
    @memset(c, 0.0);
    @memset(lb, 0.0);
    @memset(ub, INF_BOUND);
    for (0..m) |i| init_basis[i] = n - m + i;
    return .{
        .m = m,
        .n = n,
        .a_col = a_col,
        .b = b,
        .c = c,
        .lb = lb,
        .ub = ub,
        .init_basis = init_basis,
    };
}

/// 1. Multi-dimensional knapsack LP relaxation with upper bounds (heavy bound flipping!)
///    min -sum v_j x_j  s.t.  sum w_{i,j} x_j + s_i = cap_i,  0 <= x_j <= 1, s_i >= 0
///    Notice c_j = -v_j < 0 with 0 <= x_j <= 1 is initially dual-feasible at x_j = u_j = 1!
///    Wait: with slack basis s_i >= 0 (c_s = 0), d_j = -v_j < 0 is dual-feasible if x_j starts at u_j = 1!
pub fn buildKnapsackLp(alloc: std.mem.Allocator, m: usize, k_vars: usize, seed: u64) !LpInstance {
    var rng = seed;
    const n = k_vars + m;
    const lp = try allocLp(alloc, m, n);

    for (0..k_vars) |j| {
        lp.c[j] = -@as(f64, @floatFromInt(randInt(&rng, 15, 85)));
        lp.lb[j] = 0.0;
        lp.ub[j] = 1.0;
    }
    for (0..m) |i| {
        var row_total: f64 = 0.0;
        for (0..k_vars) |j| {
            const w: f64 = @floatFromInt(randInt(&rng, 2, 18));
            lp.a_col[j * m + i] = w;
            row_total += w;
        }
        lp.a_col[(k_vars + i) * m + i] = 1.0;
        lp.lb[k_vars + i] = 0.0;
        lp.ub[k_vars + i] = INF_BOUND;
        lp.c[k_vars + i] = 0.0;
        lp.b[i] = @round(row_total * 0.42);
    }
    return lp;
}

/// 2. Production & inventory LP with mixed-sign costs + one-sided slacks (requires Dual Phase I!)
pub fn buildProductionPhase1Lp(alloc: std.mem.Allocator, periods: usize, items: usize, seed: u64) !LpInstance {
    var rng = seed;
    // Constraints:
    //   - periods * items inventory balance equations (or <= demand + production bounds)
    //   - periods capacity constraints
    // Formulate as: m = periods * items + periods, with bounded x, inventory I, and slacks s >= 0.
    // Some primal variables have c_j < 0 and ub = +INF on slack, or negative reduced costs on one-sided vars!
    const n_prod = periods * items;
    const n_inv = periods * items;
    const m = periods * items + periods;
    const n = n_prod + n_inv + m;
    const lp = try allocLp(alloc, m, n);

    for (0..periods) |t| {
        for (0..items) |p| {
            const row = t * items + p;
            const prod_col = row;
            const inv_col = n_prod + row;
            const slack_col = n_prod + n_inv + row;

            // Production cost positive, inventory holding cost positive
            lp.c[prod_col] = @as(f64, @floatFromInt(randInt(&rng, 10, 35)));
            lp.lb[prod_col] = 0.0;
            lp.ub[prod_col] = @as(f64, @floatFromInt(randInt(&rng, 22, 42)));

            lp.c[inv_col] = @as(f64, @floatFromInt(randInt(&rng, 2, 7)));
            lp.lb[inv_col] = 0.0;
            lp.ub[inv_col] = 60.0;

            // Balance: prod[t,p] + inv[t-1,p] - inv[t,p] - surplus[t,p] = demand[t,p]
            lp.a_col[prod_col * m + row] = 1.0;
            lp.a_col[inv_col * m + row] = -1.0;
            if (t + 1 < periods) {
                const next_row = (t + 1) * items + p;
                lp.a_col[inv_col * m + next_row] = 1.0;
            }
            // Surplus slack with small penalty (one-sided [0, INF))
            lp.a_col[slack_col * m + row] = -1.0;
            lp.c[slack_col] = 80.0;
            lp.lb[slack_col] = 0.0;
            lp.ub[slack_col] = INF_BOUND;

            lp.b[row] = @as(f64, @floatFromInt(randInt(&rng, 10, 24)));

            // Resource usage in period t
            const cap_row = periods * items + t;
            lp.a_col[prod_col * m + cap_row] = @as(f64, @floatFromInt(randInt(&rng, 1, 3)));
        }
        const cap_row = periods * items + t;
        const cap_slack = n_prod + n_inv + cap_row;
        lp.a_col[cap_slack * m + cap_row] = 1.0;
        lp.c[cap_slack] = 0.0;
        lp.lb[cap_slack] = 0.0;
        lp.ub[cap_slack] = INF_BOUND;
        lp.b[cap_row] = @as(f64, @floatFromInt(items * 45));
    }

    // Force an initially dual-infeasible starting basis by putting some bounded prod cols into basis!
    for (0..@min(m, n_prod)) |i| {
        if ((i % 3) == 0) {
            lp.init_basis[i] = i;
        }
    }
    return lp;
}

/// 3. Capacitated Min-Cost Network Flow LP (requires Phase I due to mixed edge signs & flow bounds)
pub fn buildNetworkFlowLp(alloc: std.mem.Allocator, n_nodes: usize, seed: u64) !LpInstance {
    var rng = seed;
    // Build directed ring + chords + one slack/artificial sink column per node to keep full row rank
    const n_arcs = n_nodes * 3;
    const m = n_nodes;
    const n = n_arcs + m;
    const lp = try allocLp(alloc, m, n);

    for (0..n_arcs) |e| {
        const u = e % n_nodes;
        const step = 1 + (e / n_nodes) * 2 + (splitmix64(&rng) % 2);
        const v = (u + step) % n_nodes;
        const dst = if (v == u) (u + 1) % n_nodes else v;

        lp.a_col[e * m + u] = 1.0;
        lp.a_col[e * m + dst] = -1.0;
        lp.c[e] = @as(f64, @floatFromInt(randInt(&rng, 2, 25)));
        lp.lb[e] = 0.0;
        lp.ub[e] = @as(f64, @floatFromInt(randInt(&rng, 18, 45)));
    }
    // Node supply/demand with bounded high-cost slack dump at each node (guarantees feasibility)
    var net_sup: i64 = 0;
    for (0..n_nodes) |i| {
        const sup = if (i + 1 < n_nodes) blk: {
            const v = randInt(&rng, -12, 12);
            net_sup += v;
            break :blk v;
        } else -net_sup;
        lp.b[i] = @floatFromInt(sup);

        const sc = n_arcs + i;
        lp.a_col[sc * m + i] = 1.0;
        lp.c[sc] = 120.0;
        lp.lb[sc] = -20.0;
        lp.ub[sc] = 20.0;
    }
    return lp;
}

/// 4. Dual-infeasible / Primal-unbounded LP to verify Phase I detects dual infeasibility
pub fn buildDualInfeasibleLp(alloc: std.mem.Allocator) !LpInstance {
    // min -x0 - x1 s.t. x0 - x1 + s0 = 2, x0 >= 0, x1 >= 0, s0 >= 0 (x1 -> +inf, x0 = x1 -> unbounded!)
    const m: usize = 1;
    const n: usize = 3;
    const lp = try allocLp(alloc, m, n);
    lp.a_col[0] = 1.0;
    lp.a_col[1] = -1.0;
    lp.a_col[2] = 1.0;
    lp.b[0] = 2.0;
    lp.c[0] = -1.0;
    lp.c[1] = -1.0;
    lp.c[2] = 0.0;
    lp.lb[0] = 0.0; lp.ub[0] = INF_BOUND;
    lp.lb[1] = 0.0; lp.ub[1] = INF_BOUND;
    lp.lb[2] = 0.0; lp.ub[2] = INF_BOUND;
    return lp;
}
