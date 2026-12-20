const std = @import("std");
const types = @import("types.zig");

const Var = types.Var;
const Lit = types.Lit;
const LBool = types.LBool;
const QbfFormula = types.QbfFormula;

/// Independent exact recursive semantic QBF evaluator (minimax over quantifier prefix).
/// Used as a ground-truth soundness oracle on small/medium instances (n <= 18).
pub fn evalExact(alloc: std.mem.Allocator, f: *const QbfFormula) !bool {
    // Sort variables by ascending quantifier block level
    const order = try alloc.alloc(Var, f.num_vars);
    for (0..f.num_vars) |i| order[i] = @intCast(i);

    const Ctx = struct {
        qlevel: []const u32,
        pub fn lessThan(ctx: @This(), a: Var, b: Var) bool {
            if (ctx.qlevel[a] != ctx.qlevel[b]) return ctx.qlevel[a] < ctx.qlevel[b];
            return a < b;
        }
    };
    std.sort.block(Var, order, Ctx{ .qlevel = f.qlevel }, Ctx.lessThan);

    const assign = try alloc.alloc(LBool, f.num_vars);
    @memset(assign, .undef);

    return evalRec(f, order, 0, assign);
}

fn evalMatrixStatus(f: *const QbfFormula, assign: []const LBool) LBool {
    var all_sat = true;
    for (f.clauses) |cl| {
        var sat = false;
        var has_undef = false;
        for (cl) |l| {
            const v = assign[types.litVar(l)];
            const lv = if (types.litIsNeg(l)) v.neg() else v;
            if (lv == .t) {
                sat = true;
                break;
            } else if (lv == .undef) {
                has_undef = true;
            }
        }
        if (!sat) {
            if (!has_undef) return .f;
            all_sat = false;
        }
    }
    return if (all_sat) .t else .undef;
}

fn evalRec(f: *const QbfFormula, order: []const Var, depth: usize, assign: []LBool) bool {
    const st = evalMatrixStatus(f, assign);
    if (st == .t) return true;
    if (st == .f) return false;
    if (depth >= order.len) return false;

    const v = order[depth];
    if (f.quant[v] == .exists) {
        assign[v] = .t;
        if (evalRec(f, order, depth + 1, assign)) {
            assign[v] = .undef;
            return true;
        }
        assign[v] = .f;
        const r = evalRec(f, order, depth + 1, assign);
        assign[v] = .undef;
        return r;
    } else {
        assign[v] = .t;
        if (!evalRec(f, order, depth + 1, assign)) {
            assign[v] = .undef;
            return false;
        }
        assign[v] = .f;
        const r = evalRec(f, order, depth + 1, assign);
        assign[v] = .undef;
        return r;
    }
}
