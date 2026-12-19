const std = @import("std");
const types = @import("types.zig");
const dep_mod = @import("dep_scheme.zig");

const Var = types.Var;
const Lit = types.Lit;
const Quant = types.Quant;
const LBool = types.LBool;
const QbfFormula = types.QbfFormula;
const SolveStats = types.SolveStats;
const SolveResult = types.SolveResult;
const DepScheme = dep_mod.DepScheme;

const ReasonKind = enum(u8) {
    none = 0,
    clause = 1,
    cube = 2,
};

const Reason = struct {
    kind: ReasonKind = .none,
    ref: u32 = 0,
};

const ClauseOrCube = struct {
    lits: []Lit,
    learnt: bool,
};

const PropOutcome = union(enum) {
    ok,
    conflict: u32, // clause index
    solution: u32, // cube index
};

const LearnOutcome = union(enum) {
    formula_false,
    formula_true,
    backjump: struct {
        bt_level: u32,
        assert_lit: Lit,
        reason: Reason,
    },
};

/// Full QCDCL (Quantified Conflict-Driven Clause & Cube Learning) QBF Solver.
pub const QcdclSolver = struct {
    alloc: std.mem.Allocator,
    formula: *const QbfFormula,
    dep: DepScheme,
    num_vars: u32,
    num_orig_clauses: u32,

    clauses: std.ArrayListUnmanaged(ClauseOrCube) = .empty,
    cubes: std.ArrayListUnmanaged(ClauseOrCube) = .empty,
    clause_occ: []std.ArrayListUnmanaged(u32),
    cube_occ: []std.ArrayListUnmanaged(u32),

    assigns: []LBool,
    dlevel: []u32,
    trail_pos: []u32,
    reason: []Reason,
    saved_phase: []bool,
    activity: []f64,
    var_inc: f64 = 1.0,

    trail: std.ArrayListUnmanaged(Lit) = .empty,
    trail_lim: std.ArrayListUnmanaged(usize) = .empty,
    qhead: usize = 0,

    /// Reusable scratch buffer for Q-resolution and reduction
    work_buf: std.ArrayListUnmanaged(Lit) = .empty,
    cover_used: []bool,

    stats: SolveStats = .{},

    pub fn solve(alloc: std.mem.Allocator, formula: *const QbfFormula) !SolveResult {
        const n = formula.num_vars;
        const dep = try DepScheme.build(alloc, formula);

        const num_lits = @as(usize, n) * 2;
        const clause_occ = try alloc.alloc(std.ArrayListUnmanaged(u32), num_lits);
        const cube_occ = try alloc.alloc(std.ArrayListUnmanaged(u32), num_lits);
        for (clause_occ) |*l| l.* = .empty;
        for (cube_occ) |*l| l.* = .empty;

        const assigns = try alloc.alloc(LBool, n);
        const dlevel = try alloc.alloc(u32, n);
        const trail_pos = try alloc.alloc(u32, n);
        const reason = try alloc.alloc(Reason, n);
        const saved_phase = try alloc.alloc(bool, n);
        const activity = try alloc.alloc(f64, n);
        const cover_used = try alloc.alloc(bool, n);

        @memset(assigns, .undef);
        @memset(dlevel, 0);
        @memset(trail_pos, 0);
        @memset(reason, .{});
        @memset(saved_phase, false);
        @memset(activity, 0.0);
        @memset(cover_used, false);

        var self = QcdclSolver{
            .alloc = alloc,
            .formula = formula,
            .dep = dep,
            .num_vars = n,
            .num_orig_clauses = 0,
            .clause_occ = clause_occ,
            .cube_occ = cube_occ,
            .assigns = assigns,
            .dlevel = dlevel,
            .trail_pos = trail_pos,
            .reason = reason,
            .saved_phase = saved_phase,
            .activity = activity,
            .cover_used = cover_used,
        };
        self.stats.rrs_pruned_deps = dep.pruned_deps;

        // Load and statically universally-reduce all initial clauses using D_rrs
        for (formula.clauses) |raw| {
            self.work_buf.clearRetainingCapacity();
            var taut = false;
            for (raw) |l| {
                var dup = false;
                for (self.work_buf.items) |prev| {
                    if (prev == l) {
                        dup = true;
                        break;
                    }
                    if (prev == types.litNeg(l)) {
                        taut = true;
                        break;
                    }
                }
                if (taut) break;
                if (!dup) {
                    try self.work_buf.append(alloc, l);
                    self.activity[types.litVar(l)] += 1.0;
                }
            }
            if (taut) continue;

            self.universalReduce(&self.work_buf);
            if (self.work_buf.items.len == 0) {
                return .{ .is_true = false, .stats = self.stats };
            }

            const cref = try self.addClauseInternal(self.work_buf.items, false);
            if (self.clauses.items[cref].lits.len == 1) {
                const unit0 = self.clauses.items[cref].lits[0];
                const ev = self.litVal(unit0);
                if (ev == .f) {
                    return .{ .is_true = false, .stats = self.stats };
                } else if (ev == .undef) {
                    try self.enqueue(unit0, .{ .kind = .clause, .ref = cref });
                }
            }
        }
        self.num_orig_clauses = @intCast(self.clauses.items.len);

        // Trivial empty formula is TRUE
        if (self.num_orig_clauses == 0) {
            return .{ .is_true = true, .stats = self.stats };
        }

        const is_true = try self.search();
        return .{ .is_true = is_true, .stats = self.stats };
    }

    inline fn litVal(self: *const QcdclSolver, l: Lit) LBool {
        const v = self.assigns[types.litVar(l)];
        return if (types.litIsNeg(l)) v.neg() else v;
    }

    inline fn currentLevel(self: *const QcdclSolver) u32 {
        return @intCast(self.trail_lim.items.len);
    }

    fn newDecisionLevel(self: *QcdclSolver) !void {
        try self.trail_lim.append(self.alloc, self.trail.items.len);
    }

    fn enqueue(self: *QcdclSolver, lit: Lit, r: Reason) !void {
        const v = types.litVar(lit);
        self.assigns[v] = if (types.litIsNeg(lit)) .f else .t;
        self.dlevel[v] = self.currentLevel();
        self.trail_pos[v] = @intCast(self.trail.items.len);
        self.reason[v] = r;
        try self.trail.append(self.alloc, lit);
    }

    fn cancelUntil(self: *QcdclSolver, target_level: u32) void {
        if (self.currentLevel() <= target_level) return;
        const lim = self.trail_lim.items[target_level];
        while (self.trail.items.len > lim) {
            const lit = self.trail.pop().?;
            const v = types.litVar(lit);
            self.saved_phase[v] = !types.litIsNeg(lit);
            self.assigns[v] = .undef;
            self.reason[v] = .{};
        }
        self.qhead = lim;
        self.trail_lim.shrinkRetainingCapacity(target_level);
    }

    fn addClauseInternal(self: *QcdclSolver, lits: []const Lit, learnt: bool) !u32 {
        const copy = try self.alloc.dupe(Lit, lits);
        const cref: u32 = @intCast(self.clauses.items.len);
        try self.clauses.append(self.alloc, .{ .lits = copy, .learnt = learnt });
        for (copy) |l| {
            try self.clause_occ[l].append(self.alloc, cref);
        }
        if (learnt) self.stats.learned_clauses += 1;
        return cref;
    }

    fn addCubeInternal(self: *QcdclSolver, lits: []const Lit, learnt: bool) !u32 {
        const copy = try self.alloc.dupe(Lit, lits);
        const kref: u32 = @intCast(self.cubes.items.len);
        try self.cubes.append(self.alloc, .{ .lits = copy, .learnt = learnt });
        for (copy) |l| {
            try self.cube_occ[l].append(self.alloc, kref);
        }
        if (learnt) self.stats.learned_cubes += 1;
        return kref;
    }

    fn bumpVar(self: *QcdclSolver, v: Var) void {
        self.activity[v] += self.var_inc;
        if (self.activity[v] > 1e100) {
            for (self.activity) |*a| a.* *= 1e-100;
            self.var_inc *= 1e-100;
        }
    }

    /// Apply universal reduction to a clause using D_rrs:
    /// Delete any universal literal `u` that has no existential `e` in the clause with (u, e) in D_rrs.
    fn universalReduce(self: *QcdclSolver, buf: *std.ArrayListUnmanaged(Lit)) void {
        var write_idx: usize = 0;
        for (buf.items) |l| {
            const v = types.litVar(l);
            if (self.formula.quant[v] == .exists) {
                buf.items[write_idx] = l;
                write_idx += 1;
            } else {
                var keep = false;
                for (buf.items) |other| {
                    const ov = types.litVar(other);
                    if (self.formula.quant[ov] == .exists and self.dep.dependsRrs(v, ov)) {
                        keep = true;
                        break;
                    }
                }
                if (keep) {
                    buf.items[write_idx] = l;
                    write_idx += 1;
                } else {
                    self.stats.univ_reductions += 1;
                }
            }
        }
        buf.shrinkRetainingCapacity(write_idx);
    }

    /// Apply existential reduction to a cube using standard prefix D_std:
    /// Delete any existential literal `e` whose qlevel > max qlevel of all universals in the cube.
    fn existentialReduce(self: *QcdclSolver, buf: *std.ArrayListUnmanaged(Lit)) void {
        var has_u = false;
        var max_u_qlevel: u32 = 0;
        for (buf.items) |l| {
            const v = types.litVar(l);
            if (self.formula.quant[v] == .forall) {
                if (!has_u or self.formula.qlevel[v] > max_u_qlevel) {
                    max_u_qlevel = self.formula.qlevel[v];
                    has_u = true;
                }
            }
        }
        var write_idx: usize = 0;
        for (buf.items) |l| {
            const v = types.litVar(l);
            if (self.formula.quant[v] == .forall or (has_u and self.formula.qlevel[v] < max_u_qlevel)) {
                buf.items[write_idx] = l;
                write_idx += 1;
            } else {
                self.stats.exist_reductions += 1;
            }
        }
        buf.shrinkRetainingCapacity(write_idx);
    }

    /// Combined Clause + Cube unit propagation.
    fn propagate(self: *QcdclSolver) !PropOutcome {
        while (self.qhead < self.trail.items.len) {
            const p = self.trail.items[self.qhead];
            self.qhead += 1;

            // 1. Clause propagation on clauses containing ~p (which just became FALSE)
            const falsified = types.litNeg(p);
            for (self.clause_occ[falsified].items) |cref| {
                const cl = self.clauses.items[cref].lits;
                var satisfied = false;
                var undef_e_cnt: u32 = 0;
                var unit_e: Lit = 0;
                var undef_u_cnt: u32 = 0;

                for (cl) |l| {
                    const ev = self.litVal(l);
                    if (ev == .t) {
                        satisfied = true;
                        break;
                    } else if (ev == .undef) {
                        if (self.formula.quant[types.litVar(l)] == .exists) {
                            undef_e_cnt += 1;
                            unit_e = l;
                        } else {
                            undef_u_cnt += 1;
                        }
                    }
                }
                if (satisfied) continue;

                if (undef_e_cnt == 0) {
                    // All existentials are FALSE and no literal is TRUE -> Conflict!
                    return .{ .conflict = cref };
                }
                if (undef_e_cnt == 1 and undef_u_cnt == 0) {
                    // Unit existential clause (with all universals already FALSE)
                    self.stats.clause_props += 1;
                    try self.enqueue(unit_e, .{ .kind = .clause, .ref = cref });
                }
            }

            // 2. Cube propagation on learned cubes containing p (which just became TRUE)
            for (self.cube_occ[p].items) |kref| {
                const kb = self.cubes.items[kref].lits;
                var falsified_cube = false;
                var undef_u_cnt: u32 = 0;
                var unit_u: Lit = 0;
                var undef_e_cnt: u32 = 0;

                for (kb) |l| {
                    const ev = self.litVal(l);
                    if (ev == .f) {
                        falsified_cube = true;
                        break;
                    } else if (ev == .undef) {
                        if (self.formula.quant[types.litVar(l)] == .forall) {
                            undef_u_cnt += 1;
                            unit_u = l;
                        } else {
                            undef_e_cnt += 1;
                        }
                    }
                }
                if (falsified_cube) continue;

                if (undef_u_cnt == 0) {
                    // All universals in cube are TRUE and no literal is FALSE -> Solution!
                    return .{ .solution = kref };
                }
                if (undef_u_cnt == 1 and undef_e_cnt == 0) {
                    // Unit universal cube: force ~unit_u to avoid satisfying cube!
                    self.stats.cube_props += 1;
                    try self.enqueue(types.litNeg(unit_u), .{ .kind = .cube, .ref = kref });
                }
            }
        }
        return .ok;
    }

    /// Resolve `self.work_buf` with `other_lits` on pivot variable `pivot_var`.
    fn resolveWith(self: *QcdclSolver, other_lits: []const Lit, pivot_var: Var) !void {
        self.stats.qres_steps += 1;
        // Remove pivot from work_buf
        var w: usize = 0;
        for (self.work_buf.items) |l| {
            if (types.litVar(l) != pivot_var) {
                self.work_buf.items[w] = l;
                w += 1;
            }
        }
        self.work_buf.shrinkRetainingCapacity(w);

        // Union with other_lits (excluding pivot_var and duplicates)
        for (other_lits) |ol| {
            const ov = types.litVar(ol);
            if (ov == pivot_var) continue;
            var exists = false;
            for (self.work_buf.items) |cur| {
                if (cur == ol) {
                    exists = true;
                    break;
                }
            }
            if (!exists) {
                try self.work_buf.append(self.alloc, ol);
                self.bumpVar(ov);
            }
        }
    }

    /// Conflict Analysis via Q-Resolution with D_rrs Universal Reduction.
    fn analyzeConflict(self: *QcdclSolver, confl_cref: u32) !LearnOutcome {
        self.stats.conflicts += 1;
        self.work_buf.clearRetainingCapacity();
        for (self.clauses.items[confl_cref].lits) |l| {
            try self.work_buf.append(self.alloc, l);
            self.bumpVar(types.litVar(l));
        }
        self.universalReduce(&self.work_buf);

        while (true) {
            if (self.work_buf.items.len == 0) return .formula_false;

            // Find max decision level among existential literals and count them
            var has_e = false;
            var max_e_dl: u32 = 0;
            var cnt_max_e: u32 = 0;
            var unique_e: Lit = 0;
            var best_e_pos: u32 = 0;
            var best_e_var: Var = 0;
            var found_max_e_pivot = false;

            for (self.work_buf.items) |l| {
                const v = types.litVar(l);
                if (self.formula.quant[v] != .exists) continue;
                const dl = self.dlevel[v];
                if (!has_e or dl > max_e_dl) {
                    has_e = true;
                    max_e_dl = dl;
                    cnt_max_e = 1;
                    unique_e = l;
                    found_max_e_pivot = false;
                    if (self.reason[v].kind == .clause) {
                        best_e_var = v;
                        best_e_pos = self.trail_pos[v];
                        found_max_e_pivot = true;
                    }
                } else if (dl == max_e_dl) {
                    cnt_max_e += 1;
                    if (self.reason[v].kind == .clause and (!found_max_e_pivot or self.trail_pos[v] > best_e_pos)) {
                        best_e_var = v;
                        best_e_pos = self.trail_pos[v];
                        found_max_e_pivot = true;
                    }
                }
            }

            if (!has_e) return .formula_false;

            // Check if any universal literal in work_buf is unassigned or at dlevel >= max_e_dl
            var blocking_u: ?Var = null;
            for (self.work_buf.items) |l| {
                const v = types.litVar(l);
                if (self.formula.quant[v] != .forall) continue;
                if (self.assigns[v] == .undef or self.dlevel[v] >= max_e_dl) {
                    blocking_u = v;
                    break;
                }
            }

            if (max_e_dl == 0) {
                if (blocking_u) |bu| {
                    // Must resolve away an existential that depends on unassigned universal `bu`
                    var piv_v: Var = 0;
                    var piv_pos: u32 = 0;
                    var found = false;
                    for (self.work_buf.items) |l| {
                        const ev = types.litVar(l);
                        if (self.formula.quant[ev] == .exists and
                            self.dep.dependsRrs(bu, ev) and
                            self.reason[ev].kind == .clause)
                        {
                            if (!found or self.trail_pos[ev] >= piv_pos) {
                                piv_v = ev;
                                piv_pos = self.trail_pos[ev];
                                found = true;
                            }
                        }
                    }
                    if (!found) return .formula_false;
                    const r = self.reason[piv_v];
                    try self.resolveWith(self.clauses.items[r.ref].lits, piv_v);
                    self.universalReduce(&self.work_buf);
                    continue;
                }
                return .formula_false;
            }

            // If >1 existentials at max_e_dl, resolve the most-recently propagated one
            if (cnt_max_e > 1 and found_max_e_pivot) {
                const r = self.reason[best_e_var];
                try self.resolveWith(self.clauses.items[r.ref].lits, best_e_var);
                self.universalReduce(&self.work_buf);
                continue;
            }

            // If a universal literal is still unassigned or >= max_e_dl, resolve an existential blocking it
            if (blocking_u) |bu| {
                var piv_v: Var = 0;
                var piv_pos: u32 = 0;
                var found = false;
                for (self.work_buf.items) |l| {
                    const ev = types.litVar(l);
                    if (self.formula.quant[ev] == .exists and
                        self.dep.dependsRrs(bu, ev) and
                        self.reason[ev].kind == .clause)
                    {
                        if (!found or self.trail_pos[ev] >= piv_pos) {
                            piv_v = ev;
                            piv_pos = self.trail_pos[ev];
                            found = true;
                        }
                    }
                }
                if (found) {
                    const r = self.reason[piv_v];
                    try self.resolveWith(self.clauses.items[r.ref].lits, piv_v);
                    self.universalReduce(&self.work_buf);
                    continue;
                }
            }

            // Clause is asserting on `unique_e`! Compute backjump level strictly < max_e_dl
            var bt_level: u32 = 0;
            for (self.work_buf.items) |l| {
                if (l == unique_e) continue;
                const dl = self.dlevel[types.litVar(l)];
                if (dl > bt_level) bt_level = dl;
            }

            const cref = try self.addClauseInternal(self.work_buf.items, true);
            return .{ .backjump = .{
                .bt_level = bt_level,
                .assert_lit = unique_e,
                .reason = .{ .kind = .clause, .ref = cref },
            } };
        }
    }

    /// Build a minimal initial cover cube from the current satisfying partial assignment
    /// (greedy hitting-set over original clauses), then apply existential reduction.
    fn buildInitialCube(self: *QcdclSolver) !void {
        self.work_buf.clearRetainingCapacity();
        @memset(self.cover_used, false);

        for (self.clauses.items[0..self.num_orig_clauses]) |cl| {
            // Check if clause is already covered by a previously picked literal
            var already = false;
            var best_lit: Lit = 0;
            var best_score: u32 = std.math.maxInt(u32);

            for (cl.lits) |l| {
                if (self.litVal(l) != .t) continue;
                const v = types.litVar(l);
                if (self.cover_used[v]) {
                    already = true;
                    break;
                }
                // Prefer existentials (which get existentially reduced!) and earlier decision levels
                const q_pen: u32 = if (self.formula.quant[v] == .forall) 10000 else 0;
                const score = q_pen + self.dlevel[v] * 16 + (self.formula.qlevel[v] & 15);
                if (score < best_score) {
                    best_score = score;
                    best_lit = l;
                }
            }
            if (!already) {
                self.cover_used[types.litVar(best_lit)] = true;
                try self.work_buf.append(self.alloc, best_lit);
            }
        }
        self.existentialReduce(&self.work_buf);
    }

    /// Satisfaction Analysis via Term Q-Resolution with Existential Reduction.
    /// If `kref` is null, starts by building an initial cover cube from the satisfied matrix.
    fn analyzeSolution(self: *QcdclSolver, kref_opt: ?u32) !LearnOutcome {
        self.stats.solutions += 1;
        if (kref_opt) |kref| {
            self.work_buf.clearRetainingCapacity();
            for (self.cubes.items[kref].lits) |l| {
                try self.work_buf.append(self.alloc, l);
                self.bumpVar(types.litVar(l));
            }
            self.existentialReduce(&self.work_buf);
        } else {
            try self.buildInitialCube();
        }

        while (true) {
            if (self.work_buf.items.len == 0) return .formula_true;

            // Find max decision level among universal literals and count them
            var has_u = false;
            var max_u_dl: u32 = 0;
            var cnt_max_u: u32 = 0;
            var unique_u: Lit = 0;
            var best_u_pos: u32 = 0;
            var best_u_var: Var = 0;
            var found_max_u_pivot = false;

            for (self.work_buf.items) |l| {
                const v = types.litVar(l);
                if (self.formula.quant[v] != .forall) continue;
                const dl = self.dlevel[v];
                if (!has_u or dl > max_u_dl) {
                    has_u = true;
                    max_u_dl = dl;
                    cnt_max_u = 1;
                    unique_u = l;
                    found_max_u_pivot = false;
                    if (self.reason[v].kind == .cube) {
                        best_u_var = v;
                        best_u_pos = self.trail_pos[v];
                        found_max_u_pivot = true;
                    }
                } else if (dl == max_u_dl) {
                    cnt_max_u += 1;
                    if (self.reason[v].kind == .cube and (!found_max_u_pivot or self.trail_pos[v] > best_u_pos)) {
                        best_u_var = v;
                        best_u_pos = self.trail_pos[v];
                        found_max_u_pivot = true;
                    }
                }
            }

            if (!has_u) return .formula_true;

            // Check if any existential literal in work_buf is unassigned or at dlevel >= max_u_dl
            var blocking_e: ?Var = null;
            for (self.work_buf.items) |l| {
                const v = types.litVar(l);
                if (self.formula.quant[v] != .exists) continue;
                if (self.assigns[v] == .undef or self.dlevel[v] >= max_u_dl) {
                    blocking_e = v;
                    break;
                }
            }

            if (max_u_dl == 0) {
                if (blocking_e) |be| {
                    var piv_v: Var = 0;
                    var piv_pos: u32 = 0;
                    var found = false;
                    for (self.work_buf.items) |l| {
                        const uv = types.litVar(l);
                        if (self.formula.quant[uv] == .forall and
                            self.formula.qlevel[uv] > self.formula.qlevel[be] and
                            self.reason[uv].kind == .cube)
                        {
                            if (!found or self.trail_pos[uv] >= piv_pos) {
                                piv_v = uv;
                                piv_pos = self.trail_pos[uv];
                                found = true;
                            }
                        }
                    }
                    if (!found) return .formula_true;
                    const r = self.reason[piv_v];
                    try self.resolveWith(self.cubes.items[r.ref].lits, piv_v);
                    self.existentialReduce(&self.work_buf);
                    continue;
                }
                return .formula_true;
            }

            if (cnt_max_u > 1 and found_max_u_pivot) {
                const r = self.reason[best_u_var];
                try self.resolveWith(self.cubes.items[r.ref].lits, best_u_var);
                self.existentialReduce(&self.work_buf);
                continue;
            }

            if (blocking_e) |be| {
                var piv_v: Var = 0;
                var piv_pos: u32 = 0;
                var found = false;
                for (self.work_buf.items) |l| {
                    const uv = types.litVar(l);
                    if (self.formula.quant[uv] == .forall and
                        self.formula.qlevel[uv] > self.formula.qlevel[be] and
                        self.reason[uv].kind == .cube)
                    {
                        if (!found or self.trail_pos[uv] >= piv_pos) {
                            piv_v = uv;
                            piv_pos = self.trail_pos[uv];
                            found = true;
                        }
                    }
                }
                if (found) {
                    const r = self.reason[piv_v];
                    try self.resolveWith(self.cubes.items[r.ref].lits, piv_v);
                    self.existentialReduce(&self.work_buf);
                    continue;
                }
            }

            // Cube is asserting on `unique_u` (forcing `~unique_u`) at bt_level < max_u_dl!
            var bt_level: u32 = 0;
            for (self.work_buf.items) |l| {
                if (l == unique_u) continue;
                const dl = self.dlevel[types.litVar(l)];
                if (dl > bt_level) bt_level = dl;
            }

            const kref = try self.addCubeInternal(self.work_buf.items, true);
            return .{ .backjump = .{
                .bt_level = bt_level,
                .assert_lit = types.litNeg(unique_u),
                .reason = .{ .kind = .cube, .ref = kref },
            } };
        }
    }

    fn allOrigClausesSatisfied(self: *const QcdclSolver) bool {
        for (self.clauses.items[0..self.num_orig_clauses]) |cl| {
            var sat = false;
            for (cl.lits) |l| {
                if (self.litVal(l) == .t) {
                    sat = true;
                    break;
                }
            }
            if (!sat) return false;
        }
        return true;
    }

    /// Pick the highest-VSIDS unassigned variable in the outermost active quantifier block.
    fn pickDecisionLit(self: *const QcdclSolver) ?Lit {
        var best_qlevel: u32 = std.math.maxInt(u32);
        var best_var: ?Var = null;
        var best_act: f64 = -1.0;

        for (0..self.num_vars) |vi| {
            const v: Var = @intCast(vi);
            if (self.assigns[v] != .undef) continue;
            const ql = self.formula.qlevel[v];
            if (ql < best_qlevel) {
                best_qlevel = ql;
                best_var = v;
                best_act = self.activity[v];
            } else if (ql == best_qlevel and self.activity[v] > best_act) {
                best_var = v;
                best_act = self.activity[v];
            }
        }

        const v = best_var orelse return null;
        const phase = self.saved_phase[v];
        return types.makeLit(v, !phase);
    }

    fn search(self: *QcdclSolver) !bool {
        var restart_idx: u32 = 1;
        var restart_limit: u64 = luby(restart_idx) * 48;
        var events_since_restart: u64 = 0;

        while (true) {
            switch (try self.propagate()) {
                .conflict => |cref| {
                    events_since_restart += 1;
                    self.var_inc *= 1.0 / 0.95;
                    switch (try self.analyzeConflict(cref)) {
                        .formula_false => return false,
                        .formula_true => return true,
                        .backjump => |bj| {
                            self.cancelUntil(bj.bt_level);
                            try self.enqueue(bj.assert_lit, bj.reason);
                        },
                    }
                },
                .solution => |kref| {
                    events_since_restart += 1;
                    self.var_inc *= 1.0 / 0.95;
                    switch (try self.analyzeSolution(kref)) {
                        .formula_true => return true,
                        .formula_false => return false,
                        .backjump => |bj| {
                            self.cancelUntil(bj.bt_level);
                            try self.enqueue(bj.assert_lit, bj.reason);
                        },
                    }
                },
                .ok => {
                    // Check if all original clauses are already satisfied -> learn cover cube!
                    if (self.allOrigClausesSatisfied()) {
                        events_since_restart += 1;
                        self.var_inc *= 1.0 / 0.95;
                        switch (try self.analyzeSolution(null)) {
                            .formula_true => return true,
                            .formula_false => return false,
                            .backjump => |bj| {
                                self.cancelUntil(bj.bt_level);
                                try self.enqueue(bj.assert_lit, bj.reason);
                            },
                        }
                        continue;
                    }

                    // Luby restart (preserves all learned clauses and learned cubes!)
                    if (events_since_restart >= restart_limit and self.currentLevel() > 0) {
                        self.cancelUntil(0);
                        self.stats.restarts += 1;
                        restart_idx += 1;
                        restart_limit = luby(restart_idx) * 48;
                        events_since_restart = 0;
                        continue;
                    }

                    // Prefix-ordered VSIDS decision
                    const dec = self.pickDecisionLit() orelse {
                        // All variables assigned without conflict or full sat (unreachable for valid PCNF)
                        return false;
                    };
                    try self.newDecisionLevel();
                    self.stats.decisions += 1;
                    try self.enqueue(dec, .{});
                },
            }
        }
    }
};

fn luby(x_in: u32) u64 {
    var x = x_in;
    var size: u32 = 1;
    var seq: u6 = 0;
    while (size < x) {
        seq += 1;
        size = (size << 1) + 1;
    }
    while (size != x) {
        size = (size - 1) >> 1;
        seq -= 1;
        if (x > size) x -= size;
    }
    return @as(u64, 1) << seq;
}
