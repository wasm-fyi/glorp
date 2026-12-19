const std = @import("std");
const model = @import("model.zig");
const simplex = @import("simplex.zig");
const cuts = @import("cuts.zig");

const MAX_VARS = model.MAX_VARS;

pub const Node = struct {
    lb: [MAX_VARS]f64,
    ub: [MAX_VARS]f64,
    dual_bound: f64,
    depth: u16,
    id: u32,
};

fn nodeOrder(_: void, a: Node, b: Node) std.math.Order {
    // Best-bound-first with depth tie-breaking (diving preference)
    if (a.dual_bound < b.dual_bound - 1e-7) return .lt;
    if (a.dual_bound > b.dual_bound + 1e-7) return .gt;
    if (a.depth > b.depth) return .lt;
    if (a.depth < b.depth) return .gt;
    return std.math.order(a.id, b.id);
}

pub const SolveReport = struct {
    optimal: bool,
    best_obj: f64,
    root_lp_obj: f64,
    root_cut_obj: f64,
    best_bound: f64,
    best_x: [MAX_VARS]f64,
    nodes_processed: u32,
    nodes_pruned: u32,
    strong_branch_probes: u32,
    heuristic_hits: u32,
    total_lp_pivots: u64,
    cut_stats: cuts.CutStats,
};

pub const BranchAndCut = struct {
    allocator: std.mem.Allocator,
    prob: *const model.MipProblem,
    root_tab: simplex.Tableau,
    work_tab: simplex.Tableau,
    probe_tab: simplex.Tableau,
    cut_pool: cuts.CutPool,

    // Pseudocosts for branching variable selection
    pseudo_down: [MAX_VARS]f64,
    pseudo_up: [MAX_VARS]f64,
    cnt_down: [MAX_VARS]u32,
    cnt_up: [MAX_VARS]u32,

    incumbent_found: bool,
    incumbent_obj: f64,
    incumbent_x: [MAX_VARS]f64,
    report: SolveReport,

    pub fn init(allocator: std.mem.Allocator, prob: *const model.MipProblem) !*BranchAndCut {
        const self = try allocator.create(BranchAndCut);
        self.allocator = allocator;
        self.prob = prob;
        self.cut_pool = cuts.CutPool.init();
        self.pseudo_down = @splat(1.0);
        self.pseudo_up = @splat(1.0);
        self.cnt_down = @splat(0);
        self.cnt_up = @splat(0);
        self.incumbent_found = false;
        self.incumbent_obj = simplex.INF;
        self.incumbent_x = @splat(0.0);
        self.report = SolveReport{
            .optimal = false,
            .best_obj = simplex.INF,
            .root_lp_obj = -simplex.INF,
            .root_cut_obj = -simplex.INF,
            .best_bound = -simplex.INF,
            .best_x = @splat(0.0),
            .nodes_processed = 0,
            .nodes_pruned = 0,
            .strong_branch_probes = 0,
            .heuristic_hits = 0,
            .total_lp_pivots = 0,
            .cut_stats = .{},
        };
        return self;
    }

    fn updateIncumbent(self: *BranchAndCut, x: []const f64) void {
        if (!self.prob.verifySolution(x, 1e-5)) return;
        const obj = self.prob.evalObj(x);
        if (!self.incumbent_found or obj < self.incumbent_obj - 1e-6) {
            self.incumbent_found = true;
            self.incumbent_obj = obj;
            for (0..self.prob.n_vars) |j| {
                self.incumbent_x[j] = if (self.prob.isIntegerVar(j)) @round(x[j]) else x[j];
            }
            self.report.best_obj = obj;
            self.report.best_x = self.incumbent_x;
            self.report.heuristic_hits += 1;
        }
    }

    /// Tail-recursive greedy repair heuristic for rounding primal heuristic (uses Wasm 3.0 tail-call!)
    fn repairStep(
        self: *const BranchAndCut,
        cand: *[MAX_VARS]f64,
        lb: []const f64,
        ub: []const f64,
        step: usize,
    ) bool {
        if (self.prob.verifySolution(cand[0..self.prob.n_vars], 1e-5)) return true;
        if (step >= 24) return false;

        // Find most violated constraint row
        var worst_r: ?usize = null;
        var worst_viol: f64 = 1e-5;
        for (0..self.prob.n_rows) |i| {
            const lhs = simplex.simdDot(self.prob.a[i][0..self.prob.n_vars], cand[0..self.prob.n_vars], self.prob.n_vars);
            const v = lhs - self.prob.b[i];
            if (v > worst_viol) {
                worst_viol = v;
                worst_r = i;
            }
        }
        const r = worst_r orelse return true;

        // Pick integer variable whose +/-1 shift reduces violation most per objective penalty
        var best_j: ?usize = null;
        var best_dir: f64 = 0.0;
        var best_ratio: f64 = -1e30;
        for (0..self.prob.n_vars) |j| {
            if (!self.prob.isIntegerVar(j)) continue;
            const aij = self.prob.a[r][j];
            if (aij > 1e-7 and cand[j] - 1.0 >= lb[j] - 1e-6) {
                const ratio = aij / (@abs(self.prob.c[j]) + 1.0);
                if (ratio > best_ratio) {
                    best_ratio = ratio;
                    best_j = j;
                    best_dir = -1.0;
                }
            } else if (aij < -1e-7 and cand[j] + 1.0 <= ub[j] + 1e-6) {
                const ratio = (-aij) / (@abs(self.prob.c[j]) + 1.0);
                if (ratio > best_ratio) {
                    best_ratio = ratio;
                    best_j = j;
                    best_dir = 1.0;
                }
            }
        }

        const j = best_j orelse return false;
        cand[j] += best_dir;
        return @call(.always_tail, repairStep, .{ self, cand, lb, ub, step + 1 });
    }

    /// Primal Rounding + LP-Reoptimize-Continuous Heuristic
    fn runPrimalHeuristic(self: *BranchAndCut, x_lp: []const f64, lb: []const f64, ub: []const f64) void {
        const n = self.prob.n_vars;
        var cand: [MAX_VARS]f64 = @splat(0.0);

        // Mode 0: Nearest rounding + greedy repair; Mode 1: Floor rounding; Mode 2: Ceil rounding
        for (0..3) |mode| {
            for (0..n) |j| {
                if (self.prob.isIntegerVar(j)) {
                    const r = switch (mode) {
                        0 => @round(x_lp[j]),
                        1 => @floor(x_lp[j]),
                        else => @ceil(x_lp[j]),
                    };
                    cand[j] = std.math.clamp(r, lb[j], ub[j]);
                } else {
                    cand[j] = std.math.clamp(x_lp[j], lb[j], ub[j]);
                }
            }

            // If pure integer problem, run tail-recursive repair directly
            var has_cont = false;
            for (0..n) |j| {
                if (!self.prob.isIntegerVar(j)) {
                    has_cont = true;
                    break;
                }
            }

            if (!has_cont) {
                if (self.repairStep(&cand, lb, ub, 0)) {
                    self.updateIncumbent(cand[0..n]);
                }
            } else {
                // Mixed-integer: fix integer vars in probe_tab and solve continuous LP!
                self.root_tab.cloneInto(&self.probe_tab);
                var ok = true;
                for (0..n) |j| {
                    if (self.prob.isIntegerVar(j)) {
                        if (!self.probe_tab.tightenBound(j, cand[j], false) or
                            !self.probe_tab.tightenBound(j, cand[j], true))
                        {
                            ok = false;
                            break;
                        }
                    } else {
                        if (!self.probe_tab.tightenBound(j, lb[j], false) or
                            !self.probe_tab.tightenBound(j, ub[j], true))
                        {
                            ok = false;
                            break;
                        }
                    }
                }
                if (ok) {
                    const res = self.probe_tab.solveDual(250, self.incumbent_obj);
                    self.report.total_lp_pivots += self.probe_tab.total_pivots;
                    if (res == .optimal) {
                        var x_fix: [MAX_VARS]f64 = @splat(0.0);
                        self.probe_tab.getPrimalSolution(x_fix[0..n]);
                        self.updateIncumbent(x_fix[0..n]);
                    }
                }
            }
        }
    }

    /// Select branching integer variable using Strong Branching (when pseudocosts uninitialized)
    /// and Reliability / Pseudocost product scoring: score = max(d-, eps) * max(d+, eps).
    fn selectBranchVar(self: *BranchAndCut, tab: *const simplex.Tableau, x_lp: []const f64) ?usize {
        const n = self.prob.n_vars;
        var frac_vars: [MAX_VARS]usize = undefined;
        var n_frac: usize = 0;

        for (0..n) |j| {
            if (!self.prob.isIntegerVar(j)) continue;
            const frac = @abs(x_lp[j] - @round(x_lp[j]));
            if (frac > 1e-5) {
                frac_vars[n_frac] = j;
                n_frac += 1;
            }
        }
        if (n_frac == 0) return null;

        // Sort candidates by closeness to 0.5 (most fractional first)
        const FracCtx = struct {
            x: []const f64,
            pub fn lessThan(ctx: @This(), a: usize, b: usize) bool {
                const fa = @abs(0.5 - (ctx.x[a] - @floor(ctx.x[a])));
                const fb = @abs(0.5 - (ctx.x[b] - @floor(ctx.x[b])));
                return fa < fb;
            }
        };
        std.sort.pdq(usize, frac_vars[0..n_frac], FracCtx{ .x = x_lp }, FracCtx.lessThan);

        var best_v: usize = frac_vars[0];
        var best_score: f64 = -1.0;
        const max_strong = @min(n_frac, 4);

        for (0..n_frac) |idx| {
            const j = frac_vars[idx];
            const f_down = x_lp[j] - @floor(x_lp[j]);
            const f_up = 1.0 - f_down;

            var est_down: f64 = undefined;
            var est_up: f64 = undefined;

            // Strong branching probe if variable has < 2 pseudocost observations & in top candidates
            if (idx < max_strong and (self.cnt_down[j] < 2 or self.cnt_up[j] < 2)) {
                // Down probe: x_j <= floor(x_lp[j])
                tab.cloneInto(&self.probe_tab);
                self.probe_tab.total_pivots = 0;
                const ok_d = self.probe_tab.tightenBound(j, @floor(x_lp[j]), true);
                var deg_d: f64 = 1e6;
                if (ok_d) {
                    const rd = self.probe_tab.solveDual(24, self.incumbent_obj);
                    self.report.total_lp_pivots += self.probe_tab.total_pivots;
                    if (rd != .infeasible) {
                        deg_d = @max(0.0, self.probe_tab.obj - tab.obj);
                    }
                }

                // Up probe: x_j >= ceil(x_lp[j])
                tab.cloneInto(&self.probe_tab);
                self.probe_tab.total_pivots = 0;
                const ok_u = self.probe_tab.tightenBound(j, @ceil(x_lp[j]), false);
                var deg_u: f64 = 1e6;
                if (ok_u) {
                    const ru = self.probe_tab.solveDual(24, self.incumbent_obj);
                    self.report.total_lp_pivots += self.probe_tab.total_pivots;
                    if (ru != .infeasible) {
                        deg_u = @max(0.0, self.probe_tab.obj - tab.obj);
                    }
                }
                self.report.strong_branch_probes += 1;

                if (deg_d < 1e5) {
                    const unit_d = deg_d / @max(f_down, 1e-4);
                    const c = @as(f64, @floatFromInt(self.cnt_down[j]));
                    self.pseudo_down[j] = (self.pseudo_down[j] * c + unit_d) / (c + 1.0);
                    self.cnt_down[j] += 1;
                }
                if (deg_u < 1e5) {
                    const unit_u = deg_u / @max(f_up, 1e-4);
                    const c = @as(f64, @floatFromInt(self.cnt_up[j]));
                    self.pseudo_up[j] = (self.pseudo_up[j] * c + unit_u) / (c + 1.0);
                    self.cnt_up[j] += 1;
                }
                est_down = deg_d;
                est_up = deg_u;
            } else {
                est_down = self.pseudo_down[j] * f_down;
                est_up = self.pseudo_up[j] * f_up;
            }

            // SCIP/CPLEX product branching score
            const score = @max(est_down, 1e-6) * @max(est_up, 1e-6);
            if (score > best_score) {
                best_score = score;
                best_v = j;
            }
        }
        return best_v;
    }

    /// Execute full Branch-and-Cut algorithm with Root GMI/MIR/Cover Cutting-Plane Loop
    pub fn solve(self: *BranchAndCut, max_nodes: u32) !SolveReport {
        const n = self.prob.n_vars;

        // 1. Build and solve root LP relaxation
        self.root_tab.initFromProblem(self.prob);
        const root_res = self.root_tab.solveDual(1200, simplex.INF);
        self.report.total_lp_pivots += self.root_tab.total_pivots;
        if (root_res != .optimal) {
            return self.report;
        }
        self.report.root_lp_obj = self.root_tab.obj;

        var x_lp: [MAX_VARS]f64 = @splat(0.0);
        self.root_tab.getPrimalSolution(x_lp[0..n]);
        self.runPrimalHeuristic(x_lp[0..n], self.prob.lb[0..n], self.prob.ub[0..n]);

        // 2. Root Cutting-Plane Loop (GMI + c-MIR + Lifted Knapsack Cover cuts)
        var prev_obj = self.root_tab.obj;
        var stale_rounds: usize = 0;

        for (0..8) |_| {
            if (self.prob.verifySolution(x_lp[0..n], 1e-5)) {
                self.updateIncumbent(x_lp[0..n]);
                break;
            }
            if (self.root_tab.n_rows + 6 >= simplex.MAX_ROWS) break;

            self.cut_pool.clear();
            cuts.generateGmiCuts(self.prob, &self.root_tab, x_lp[0..n], &self.cut_pool, &self.report.cut_stats);
            cuts.generateMirCuts(self.prob, &self.root_tab, x_lp[0..n], &self.cut_pool, &self.report.cut_stats);
            cuts.generateCoverCuts(self.prob, x_lp[0..n], &self.cut_pool, &self.report.cut_stats);

            const added = self.cut_pool.selectAndApply(&self.root_tab, 6, &self.report.cut_stats);
            if (added == 0) break;

            self.root_tab.total_pivots = 0;
            const cut_res = self.root_tab.solveDual(800, self.incumbent_obj);
            self.report.total_lp_pivots += self.root_tab.total_pivots;
            if (cut_res != .optimal) break;

            self.root_tab.getPrimalSolution(x_lp[0..n]);
            self.runPrimalHeuristic(x_lp[0..n], self.prob.lb[0..n], self.prob.ub[0..n]);

            if (self.root_tab.obj - prev_obj < 1e-4) {
                stale_rounds += 1;
                if (stale_rounds >= 2) break;
            } else {
                stale_rounds = 0;
            }
            prev_obj = self.root_tab.obj;
        }
        self.report.root_cut_obj = self.root_tab.obj;

        // Check if root cutting planes already proved integer optimality!
        if (self.incumbent_found and self.root_tab.obj >= self.incumbent_obj - 1e-5) {
            self.report.optimal = true;
            self.report.best_bound = self.incumbent_obj;
            return self.report;
        }

        // 3. Branch-and-Cut Tree Search via std.PriorityQueue (Best-Bound-First)
        var pq = std.PriorityQueue(Node, void, nodeOrder).initContext({});
        defer pq.deinit(self.allocator);

        var next_id: u32 = 1;
        const root_node = Node{
            .lb = self.prob.lb,
            .ub = self.prob.ub,
            .dual_bound = self.root_tab.obj,
            .depth = 0,
            .id = 0,
        };
        try pq.push(self.allocator, root_node);

        while (pq.pop()) |node| {
            if (self.report.nodes_processed >= max_nodes) break;

            if (self.incumbent_found and node.dual_bound >= self.incumbent_obj - 1e-5) {
                self.report.nodes_pruned += 1;
                continue;
            }

            self.report.nodes_processed += 1;

            // Warm-start node from root tableau (including all root global GMI/MIR/Cover cuts!)
            self.root_tab.cloneInto(&self.work_tab);
            self.work_tab.total_pivots = 0;

            var bounds_ok = true;
            for (0..n) |j| {
                if (!self.work_tab.tightenBound(j, node.lb[j], false) or
                    !self.work_tab.tightenBound(j, node.ub[j], true))
                {
                    bounds_ok = false;
                    break;
                }
            }
            if (!bounds_ok) {
                self.report.nodes_pruned += 1;
                continue;
            }

            const lp_res = self.work_tab.solveDual(600, self.incumbent_obj);
            self.report.total_lp_pivots += self.work_tab.total_pivots;
            if (lp_res != .optimal) {
                self.report.nodes_pruned += 1;
                continue;
            }
            if (self.incumbent_found and self.work_tab.obj >= self.incumbent_obj - 1e-5) {
                self.report.nodes_pruned += 1;
                continue;
            }

            self.work_tab.getPrimalSolution(x_lp[0..n]);

            // In-tree local GMI + MIR cut round on shallow nodes (depth 1..3)
            if (node.depth >= 1 and node.depth <= 3 and self.work_tab.n_rows + 4 < simplex.MAX_ROWS) {
                if (!self.prob.verifySolution(x_lp[0..n], 1e-5)) {
                    self.cut_pool.clear();
                    cuts.generateGmiCuts(self.prob, &self.work_tab, x_lp[0..n], &self.cut_pool, &self.report.cut_stats);
                    cuts.generateMirCuts(self.prob, &self.work_tab, x_lp[0..n], &self.cut_pool, &self.report.cut_stats);
                    const loc_added = self.cut_pool.selectAndApply(&self.work_tab, 3, &self.report.cut_stats);
                    if (loc_added > 0) {
                        self.work_tab.total_pivots = 0;
                        const r2 = self.work_tab.solveDual(400, self.incumbent_obj);
                        self.report.total_lp_pivots += self.work_tab.total_pivots;
                        if (r2 != .optimal or (self.incumbent_found and self.work_tab.obj >= self.incumbent_obj - 1e-5)) {
                            self.report.nodes_pruned += 1;
                            continue;
                        }
                        self.work_tab.getPrimalSolution(x_lp[0..n]);
                    }
                }
            }

            // Check integer feasibility of node LP solution
            if (self.prob.verifySolution(x_lp[0..n], 1e-5)) {
                self.updateIncumbent(x_lp[0..n]);
                continue;
            }

            // Periodically run primal rounding heuristic inside tree
            if (self.report.nodes_processed % 6 == 0) {
                self.runPrimalHeuristic(x_lp[0..n], node.lb[0..n], node.ub[0..n]);
                if (self.incumbent_found and self.work_tab.obj >= self.incumbent_obj - 1e-5) {
                    self.report.nodes_pruned += 1;
                    continue;
                }
            }

            // Select branching variable via Strong Branching + Pseudocosts
            const bvar = self.selectBranchVar(&self.work_tab, x_lp[0..n]) orelse continue;
            const fl = @floor(x_lp[bvar]);
            const cl = @ceil(x_lp[bvar]);

            // Create left child: x[bvar] <= fl
            if (fl >= node.lb[bvar] - 1e-6) {
                var left = node;
                left.ub[bvar] = fl;
                left.dual_bound = self.work_tab.obj;
                left.depth = node.depth + 1;
                left.id = next_id;
                next_id += 1;
                try pq.push(self.allocator, left);
            }
            // Create right child: x[bvar] >= cl
            if (cl <= node.ub[bvar] + 1e-6) {
                var right = node;
                right.lb[bvar] = cl;
                right.dual_bound = self.work_tab.obj;
                right.depth = node.depth + 1;
                right.id = next_id;
                next_id += 1;
                try pq.push(self.allocator, right);
            }
        }

        if (pq.count() == 0 and self.incumbent_found) {
            self.report.optimal = true;
            self.report.best_bound = self.incumbent_obj;
        } else if (pq.peek()) |top| {
            self.report.best_bound = top.dual_bound;
            if (self.incumbent_found and self.incumbent_obj - top.dual_bound <= 1e-4) {
                self.report.optimal = true;
            }
        }
        return self.report;
    }
};
