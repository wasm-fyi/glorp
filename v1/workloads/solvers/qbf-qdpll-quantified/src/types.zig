const std = @import("std");

pub const Var = u32;
pub const Lit = u32; // pos(v) = 2*v, neg(v) = 2*v + 1

pub inline fn posLit(v: Var) Lit {
    return v << 1;
}

pub inline fn negLit(v: Var) Lit {
    return (v << 1) | 1;
}

pub inline fn makeLit(v: Var, negated: bool) Lit {
    return (v << 1) | @as(u32, @intFromBool(negated));
}

pub inline fn litVar(l: Lit) Var {
    return l >> 1;
}

pub inline fn litIsNeg(l: Lit) bool {
    return (l & 1) != 0;
}

pub inline fn litNeg(l: Lit) Lit {
    return l ^ 1;
}

pub const Quant = enum(u8) {
    exists = 0,
    forall = 1,
};

pub const LBool = enum(u8) {
    undef = 0,
    t = 1,
    f = 2,

    pub inline fn neg(self: LBool) LBool {
        return switch (self) {
            .undef => .undef,
            .t => .f,
            .f => .t,
        };
    }
};

pub const QbfFormula = struct {
    num_vars: u32,
    num_blocks: u32,
    quant: []Quant,
    qlevel: []u32,
    clauses: [][]Lit,
    /// Optional ground truth check: if true and num_vars <= 18, verify against exact minimax oracle.
    verify_exact: bool,
    /// Optional expected truth value when known analytically by construction.
    known_truth: ?bool,

    pub fn init(alloc: std.mem.Allocator, num_vars: u32, verify_exact: bool, known_truth: ?bool) !QbfFormula {
        const quant = try alloc.alloc(Quant, num_vars);
        const qlevel = try alloc.alloc(u32, num_vars);
        @memset(quant, .exists);
        @memset(qlevel, 0);
        return .{
            .num_vars = num_vars,
            .num_blocks = 1,
            .quant = quant,
            .qlevel = qlevel,
            .clauses = &.{},
            .verify_exact = verify_exact,
            .known_truth = known_truth,
        };
    }
};

pub const QbfBuilder = struct {
    alloc: std.mem.Allocator,
    num_vars: u32,
    quant: []Quant,
    qlevel: []u32,
    clauses: std.ArrayListUnmanaged([]Lit) = .empty,
    max_block: u32 = 0,

    pub fn init(alloc: std.mem.Allocator, num_vars: u32) !QbfBuilder {
        const quant = try alloc.alloc(Quant, num_vars);
        const qlevel = try alloc.alloc(u32, num_vars);
        @memset(quant, .exists);
        @memset(qlevel, 0);
        return .{
            .alloc = alloc,
            .num_vars = num_vars,
            .quant = quant,
            .qlevel = qlevel,
        };
    }

    pub fn setBlock(self: *QbfBuilder, vars: []const Var, q: Quant, level: u32) void {
        if (level > self.max_block) self.max_block = level;
        for (vars) |v| {
            self.quant[v] = q;
            self.qlevel[v] = level;
        }
    }

    pub fn setVar(self: *QbfBuilder, v: Var, q: Quant, level: u32) void {
        if (level > self.max_block) self.max_block = level;
        self.quant[v] = q;
        self.qlevel[v] = level;
    }

    pub fn addClause(self: *QbfBuilder, lits: []const Lit) !void {
        const copy = try self.alloc.dupe(Lit, lits);
        try self.clauses.append(self.alloc, copy);
    }

    pub fn finish(self: *QbfBuilder, verify_exact: bool, known_truth: ?bool) QbfFormula {
        return .{
            .num_vars = self.num_vars,
            .num_blocks = self.max_block + 1,
            .quant = self.quant,
            .qlevel = self.qlevel,
            .clauses = self.clauses.items,
            .verify_exact = verify_exact,
            .known_truth = known_truth,
        };
    }
};

pub const SolveStats = struct {
    decisions: u64 = 0,
    clause_props: u64 = 0,
    cube_props: u64 = 0,
    conflicts: u64 = 0,
    solutions: u64 = 0,
    learned_clauses: u64 = 0,
    learned_cubes: u64 = 0,
    qres_steps: u64 = 0,
    univ_reductions: u64 = 0,
    exist_reductions: u64 = 0,
    restarts: u64 = 0,
    rrs_pruned_deps: u64 = 0,
};

pub const SolveResult = struct {
    is_true: bool,
    stats: SolveStats,
};
