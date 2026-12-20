const std = @import("std");
const types = @import("types.zig");

const Var = types.Var;
const Lit = types.Lit;
const Quant = types.Quant;
const QbfFormula = types.QbfFormula;

/// Dependency Scheme computing both the standard prefix dependency relation D_std
/// and the Reflexive Resolution-Path Dependency Scheme D_rrs (Slivovsky & Szeider 2012).
///
/// D_rrs is sound for universal reduction in Q-resolution and clause learning:
/// For universal u and existential e with qlevel[u] < qlevel[e],
/// (u, e) in D_rrs iff there exist resolution paths (over existential pivots >= qlevel[u])
/// connecting (u -> e AND ~u -> ~e) OR (u -> ~e AND ~u -> e).
pub const DepScheme = struct {
    num_vars: u32,
    /// Flat boolean matrix [u * num_vars + e] for D_rrs (true if e depends on u).
    rrs_dep: []bool,
    /// Number of standard prefix (u, e) pairs pruned by D_rrs!
    pruned_deps: u64,

    pub fn build(alloc: std.mem.Allocator, f: *const QbfFormula) !DepScheme {
        const n = f.num_vars;
        const rrs_dep = try alloc.alloc(bool, @as(usize, n) * @as(usize, n));
        @memset(rrs_dep, false);

        // Build literal occurrence lists over clauses
        const num_lits = @as(usize, n) * 2;
        const occ = try alloc.alloc(std.ArrayListUnmanaged(u32), num_lits);
        for (occ) |*list| list.* = .empty;

        for (f.clauses, 0..) |cl, ci| {
            for (cl) |l| {
                try occ[l].append(alloc, @intCast(ci));
            }
        }

        // BFS scratch buffers
        const reach_pos = try alloc.alloc(bool, num_lits);
        const reach_neg = try alloc.alloc(bool, num_lits);
        const queue = try alloc.alloc(Lit, num_lits);

        var std_pairs: u64 = 0;
        var rrs_pairs: u64 = 0;

        // For each universal variable u, compute resolution-path reachability from pos(u) and neg(u)
        // using existential pivots with qlevel >= qlevel[u].
        for (0..n) |ui| {
            const u: Var = @intCast(ui);
            if (f.quant[u] != .forall) continue;
            const u_qlevel = f.qlevel[u];

            bfsResPath(f, occ, types.posLit(u), u_qlevel, reach_pos, queue);
            bfsResPath(f, occ, types.negLit(u), u_qlevel, reach_neg, queue);

            for (0..n) |ei| {
                const e: Var = @intCast(ei);
                if (f.quant[e] != .exists) continue;
                if (f.qlevel[e] <= u_qlevel) continue;
                std_pairs += 1;

                const ep = types.posLit(e);
                const en = types.negLit(e);
                const dep = (reach_pos[ep] and reach_neg[en]) or (reach_pos[en] and reach_neg[ep]);
                if (dep) {
                    rrs_dep[@as(usize, u) * @as(usize, n) + @as(usize, e)] = true;
                    rrs_pairs += 1;
                }
            }
        }

        return .{
            .num_vars = n,
            .rrs_dep = rrs_dep,
            .pruned_deps = std_pairs - rrs_pairs,
        };
    }

    /// Returns true if existential variable `e` depends on universal variable `u` under D_rrs.
    pub inline fn dependsRrs(self: *const DepScheme, u: Var, e: Var) bool {
        return self.rrs_dep[@as(usize, u) * @as(usize, self.num_vars) + @as(usize, e)];
    }
};

/// Compute all literals reachable from `start_lit` via resolution paths over existential
/// pivots `p` with `qlevel[p] >= min_qlevel`.
fn bfsResPath(
    f: *const QbfFormula,
    occ: []const std.ArrayListUnmanaged(u32),
    start_lit: Lit,
    min_qlevel: u32,
    reached: []bool,
    queue: []Lit,
) void {
    @memset(reached, false);
    var head: usize = 0;
    var tail: usize = 0;

    // Seed: every literal in every clause containing start_lit is reachable in 1 clause step
    for (occ[start_lit].items) |ci| {
        const cl = f.clauses[ci];
        for (cl) |l| {
            if (types.litVar(l) == types.litVar(start_lit)) continue;
            if (!reached[l]) {
                reached[l] = true;
                queue[tail] = l;
                tail += 1;
            }
        }
    }

    // Expand through existential pivots p with qlevel[p] >= min_qlevel
    while (head < tail) {
        const cur = queue[head];
        head += 1;
        const v = types.litVar(cur);
        if (f.quant[v] != .exists) continue;
        if (f.qlevel[v] < min_qlevel) continue;

        const pivot = types.litNeg(cur);
        for (occ[pivot].items) |ci| {
            const cl = f.clauses[ci];
            for (cl) |l| {
                if (types.litVar(l) == v) continue;
                if (!reached[l]) {
                    reached[l] = true;
                    queue[tail] = l;
                    tail += 1;
                }
            }
        }
    }
}
