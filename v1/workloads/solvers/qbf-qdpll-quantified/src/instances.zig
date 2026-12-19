const std = @import("std");
const types = @import("types.zig");

const Var = types.Var;
const Lit = types.Lit;
const QbfBuilder = types.QbfBuilder;
const QbfFormula = types.QbfFormula;

const Rng = struct {
    state: u64,
    fn next(self: *Rng) u64 {
        var x = self.state;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.state = x;
        return x;
    }
    fn range(self: *Rng, n: u32) u32 {
        return @intCast(self.next() % n);
    }
};

/// Helper: add Tseitin clauses for `out <-> (a XOR b)`
fn addXorDef(b: *QbfBuilder, out: Var, a: Lit, c: Lit) !void {
    const o = types.posLit(out);
    const no = types.negLit(out);
    const na = types.litNeg(a);
    const nc = types.litNeg(c);
    try b.addClause(&.{ no, a, c });
    try b.addClause(&.{ no, na, nc });
    try b.addClause(&.{ o, na, c });
    try b.addClause(&.{ o, a, nc });
}

/// Helper: add Tseitin clauses for `out <-> (a AND b)`
fn addAndDef(b: *QbfBuilder, out: Var, a: Lit, c: Lit) !void {
    const o = types.posLit(out);
    const no = types.negLit(out);
    try b.addClause(&.{ no, a });
    try b.addClause(&.{ no, c });
    try b.addClause(&.{ o, types.litNeg(a), types.litNeg(c) });
}

/// Helper: add Tseitin clauses for `out <-> (a OR b)`
fn addOrDef(b: *QbfBuilder, out: Var, a: Lit, c: Lit) !void {
    const o = types.posLit(out);
    const no = types.negLit(out);
    try b.addClause(&.{ o, types.litNeg(a) });
    try b.addClause(&.{ o, types.litNeg(c) });
    try b.addClause(&.{ no, a, c });
}

/// Family 1: Quantified Parity / Q-Parity (classic Q-resolution benchmark).
/// Prefix: E x_0..x_{k-1}, A u, E t_0..t_{k-1}
/// Matrix encodes t_0 = x_0, t_i = t_{i-1} XOR x_i, and (t_{k-1} <-> u) [FALSE]
/// vs E x_0..x_{k-1}, A u, E y, E t_0..t_{k} where y can match u [TRUE].
fn buildQParity(alloc: std.mem.Allocator, k: u32, make_true: bool, verify_exact: bool) !QbfFormula {
    const extra_y: u32 = if (make_true) 1 else 0;
    const total_vars = k + 1 + extra_y + k;
    var b = try QbfBuilder.init(alloc, total_vars);

    // Block 0: E x_0..x_{k-1}
    for (0..k) |i| b.setVar(@intCast(i), .exists, 0);
    // Block 1: A u
    const u_var: Var = k;
    b.setVar(u_var, .forall, 1);
    // Block 2: E [y,] t_0..t_{k-1}
    const y_var: Var = k + 1;
    if (make_true) b.setVar(y_var, .exists, 2);
    const t_base: Var = k + 1 + extra_y;
    for (0..k) |i| b.setVar(t_base + @as(Var, @intCast(i)), .exists, 2);

    // t_0 <-> x_0
    try b.addClause(&.{ types.negLit(t_base), types.posLit(0) });
    try b.addClause(&.{ types.posLit(t_base), types.negLit(0) });

    // t_i <-> t_{i-1} XOR x_i
    for (1..k) |i| {
        const ti = t_base + @as(Var, @intCast(i));
        const tp = t_base + @as(Var, @intCast(i - 1));
        try addXorDef(&b, ti, types.posLit(tp), types.posLit(@intCast(i)));
    }

    const last_t = t_base + k - 1;
    if (make_true) {
        // (last_t XOR y) <-> u  ==> Existential player can pick y = last_t XOR u (TRUE!)
        try b.addClause(&.{ types.negLit(u_var), types.posLit(last_t), types.posLit(y_var) });
        try b.addClause(&.{ types.negLit(u_var), types.negLit(last_t), types.negLit(y_var) });
        try b.addClause(&.{ types.posLit(u_var), types.negLit(last_t), types.posLit(y_var) });
        try b.addClause(&.{ types.posLit(u_var), types.posLit(last_t), types.negLit(y_var) });
    } else {
        // last_t <-> u ==> Since u is chosen AFTER x_0..x_{k-1}, universal picks u = !last_t (FALSE!)
        try b.addClause(&.{ types.negLit(u_var), types.posLit(last_t) });
        try b.addClause(&.{ types.posLit(u_var), types.negLit(last_t) });
    }

    return b.finish(verify_exact, make_true);
}

/// Family 2: KBKF-style Multi-Alternation QBF (Kleine Buning, Karpinski, Flogel).
/// Alternating prefix: E d_0,e_0 A x_0 E d_1,e_1 A x_1 ... E f_0..f_{n-1}
/// Exponential for naive tree QDPLL without clause learning; solved smoothly by QCDCL!
fn buildKbkf(alloc: std.mem.Allocator, n: u32, flip_to_true: bool, verify_exact: bool) !QbfFormula {
    // Variables per layer i in 0..n-1: d_i, e_i (exists at 2*i), x_i (forall at 2*i+1)
    // Plus innermost block f_0..f_{n-1} (exists at 2*n)
    const total_vars = 4 * n;
    var b = try QbfBuilder.init(alloc, total_vars);

    for (0..n) |ii| {
        const i: Var = @intCast(ii);
        b.setVar(3 * i, .exists, 2 * i); // d_i
        b.setVar(3 * i + 1, .exists, 2 * i); // e_i
        b.setVar(3 * i + 2, .forall, 2 * i + 1); // x_i
    }
    const f_base: Var = 3 * n;
    for (0..n) |ii| {
        b.setVar(f_base + @as(Var, @intCast(ii)), .exists, 2 * n);
    }

    // Initial clause (~d_0 v ~e_0)
    try b.addClause(&.{ types.negLit(0), types.negLit(1) });

    // Chain clauses linking layer i to layer i+1
    for (0..n - 1) |ii| {
        const i: Var = @intCast(ii);
        const di = 3 * i;
        const ei = 3 * i + 1;
        const xi = 3 * i + 2;
        const dn = 3 * (i + 1);
        const en = 3 * (i + 1) + 1;

        try b.addClause(&.{ types.posLit(di), types.negLit(xi), types.negLit(dn), types.negLit(en) });
        try b.addClause(&.{ types.posLit(ei), types.posLit(xi), types.negLit(dn), types.negLit(en) });
    }

    // Bottom layer linking d_{n-1}, e_{n-1}, x_{n-1} to f_0..f_{n-1}
    const d_last = 3 * (n - 1);
    const e_last = 3 * (n - 1) + 1;
    const x_last = 3 * (n - 1) + 2;

    var c1 = try alloc.alloc(Lit, 2 + n);
    c1[0] = types.posLit(d_last);
    c1[1] = types.negLit(x_last);
    for (0..n) |ii| c1[2 + ii] = types.negLit(f_base + @as(Var, @intCast(ii)));
    try b.addClause(c1);

    var c2 = try alloc.alloc(Lit, 2 + n);
    c2[0] = types.posLit(e_last);
    c2[1] = types.posLit(x_last);
    for (0..n) |ii| c2[2 + ii] = types.negLit(f_base + @as(Var, @intCast(ii)));
    try b.addClause(c2);

    // Terminal clauses forcing f_i against x_i (classic UNSAT unless flip_to_true relaxes one)
    for (0..n) |ii| {
        const i: Var = @intCast(ii);
        const xi = 3 * i + 2;
        const fi = f_base + i;
        if (!flip_to_true or i + 1 < n) {
            try b.addClause(&.{ types.posLit(xi), types.posLit(fi) });
        }
        try b.addClause(&.{ types.negLit(xi), types.posLit(fi) });
    }

    return b.finish(verify_exact, flip_to_true);
}

/// Family 3: Two-Player Positional Strategy Game (4-ply alternating E-A-E-A-E).
/// Models a 2-player strategic resource-control game with secret objectives and
/// decoupled side-lanes (also exercises D_rrs dependency pruning!).
fn buildTwoPlayerGame(alloc: std.mem.Allocator, seed: u64, n_lanes: u32, verify_exact: bool) !QbfFormula {
    // Per lane: e1 (ply 0), a1 (ply 1), e2 (ply 2), a2 (ply 3), win_lane (aux ply 4)
    // Plus 2 global coupling variables (g_e at ply 0, g_a at ply 1) and global goal aux.
    const per_lane = 5;
    const total_vars = n_lanes * per_lane + 2;
    var b = try QbfBuilder.init(alloc, total_vars);
    var rng = Rng{ .state = seed };

    const g_e: Var = n_lanes * per_lane;
    const g_a: Var = g_e + 1;
    b.setVar(g_e, .exists, 0);
    b.setVar(g_a, .forall, 1);

    for (0..n_lanes) |li| {
        const l: Var = @intCast(li);
        const base = l * per_lane;
        const e1 = base;
        const a1 = base + 1;
        const e2 = base + 2;
        const a2 = base + 3;
        const aux = base + 4;

        b.setVar(e1, .exists, 0);
        b.setVar(a1, .forall, 1);
        b.setVar(e2, .exists, 2);
        b.setVar(a2, .forall, 3);
        b.setVar(aux, .exists, 4);

        // Lane interaction clauses: existential must match/counter adversary moves
        const p0 = (rng.next() & 1) != 0;
        const p1 = (rng.next() & 1) != 0;
        try addXorDef(&b, aux, types.makeLit(e1, p0), types.makeLit(a1, p1));

        // Play rules coupling ply 2 and ply 3 to lane outcome
        try b.addClause(&.{ types.posLit(aux), types.posLit(e2), types.negLit(a2) });
        try b.addClause(&.{ types.negLit(aux), types.negLit(e2), types.posLit(a2) });
        if ((rng.next() % 3) == 0) {
            try b.addClause(&.{ types.posLit(g_e), types.negLit(g_a), types.posLit(e2), types.posLit(a2) });
        } else {
            try b.addClause(&.{ types.negLit(g_e), types.posLit(g_a), types.posLit(e2), types.negLit(a1) });
        }
    }

    // Cross-lane objective constraints
    if (n_lanes >= 2) {
        for (0..n_lanes - 1) |li| {
            const l: Var = @intCast(li);
            const e2_a = l * per_lane + 2;
            const e2_b = (l + 1) * per_lane + 2;
            const a1_a = l * per_lane + 1;
            const a2_b = (l + 1) * per_lane + 3;
            try b.addClause(&.{ types.posLit(e2_a), types.posLit(e2_b), types.posLit(a1_a) });
            try b.addClause(&.{ types.negLit(e2_a), types.negLit(e2_b), types.negLit(a2_b) });
        }
    }

    return b.finish(verify_exact, null);
}

/// Family 4: Disjoint Multi-Cone Circuit Synthesis / Equivalence 3-QBF (E params A inputs E gates).
/// Features independent circuit cones so D_rrs prunes many spurious universal-existential dependencies!
fn buildCircuitSynthesis(alloc: std.mem.Allocator, num_cones: u32, solvable: bool, seed: u64, verify_exact: bool) !QbfFormula {
    // Per cone: 2 existential params (p0, p1 at level 0), 2 universal inputs (i0, i1 at level 1),
    // 3 internal existential gates (g0, g1, g2 at level 2) -> 7 vars per cone.
    const per_cone = 7;
    const total_vars = num_cones * per_cone;
    var b = try QbfBuilder.init(alloc, total_vars);
    var rng = Rng{ .state = seed };

    for (0..num_cones) |ci| {
        const c: Var = @intCast(ci);
        const base = c * per_cone;
        const p0 = base;
        const p1 = base + 1;
        const in0 = base + 2;
        const in1 = base + 3;
        const g0 = base + 4;
        const g1 = base + 5;
        const g2 = base + 6;

        b.setVar(p0, .exists, 0);
        b.setVar(p1, .exists, 0);
        b.setVar(in0, .forall, 1);
        b.setVar(in1, .forall, 1);
        b.setVar(g0, .exists, 2);
        b.setVar(g1, .exists, 2);
        b.setVar(g2, .exists, 2);

        // Configurable logic gate: g0 = (p0 AND in0), g1 = (p1 OR in1), g2 = g0 XOR g1
        try addAndDef(&b, g0, types.posLit(p0), types.posLit(in0));
        try addOrDef(&b, g1, types.posLit(p1), types.posLit(in1));
        try addXorDef(&b, g2, types.posLit(g0), types.posLit(g1));

        // Specification:
        // If p0=0 and p1=1: g0=0, g1=1 => g2 = 0 XOR 1 = 1 (constant TRUE for all in0, in1!)
        if (solvable or ci + 1 < num_cones) {
            // Require g2 == 1 (achievable by setting p0=0, p1=1!)
            try b.addClause(&.{types.posLit(g2)});
            // Add extra redundant-looking spec clause compatible with p0=0, p1=1
            if ((rng.next() & 1) == 0) {
                try b.addClause(&.{ types.negLit(p0), types.posLit(g1) });
            }
        } else {
            // Unsolvable cone: require g2 == in0 AND g2 == !in1 simultaneously for all (in0, in1)
            try b.addClause(&.{ types.negLit(g2), types.posLit(in0) });
            try b.addClause(&.{ types.posLit(g2), types.negLit(in0) });
            try b.addClause(&.{ types.negLit(g2), types.negLit(in1) });
        }
    }

    return b.finish(verify_exact, solvable);
}

/// Family 5: Random Structured 3-QBF / 4-QBF (Gent & Walsh Model B: each clause has
/// guaranteed universal + existential literals to avoid trivial universal-reduction emptiness).
fn buildRandomQbf(
    alloc: std.mem.Allocator,
    n_blocks: u32,
    vars_per_block: u32,
    num_clauses: u32,
    seed: u64,
    verify_exact: bool,
) !QbfFormula {
    const total_vars = n_blocks * vars_per_block;
    var b = try QbfBuilder.init(alloc, total_vars);
    var rng = Rng{ .state = seed };

    var exists_vars: std.ArrayListUnmanaged(Var) = .empty;
    var forall_vars: std.ArrayListUnmanaged(Var) = .empty;

    for (0..n_blocks) |bi| {
        const blk: u32 = @intCast(bi);
        // Innermost block is always existential (standard non-trivial PCNF)
        const is_forall = ((n_blocks - 1 - blk) & 1) == 1;
        const q: types.Quant = if (is_forall) .forall else .exists;
        for (0..vars_per_block) |vi| {
            const v: Var = blk * vars_per_block + @as(Var, @intCast(vi));
            b.setVar(v, q, blk);
            if (is_forall) {
                try forall_vars.append(alloc, v);
            } else {
                try exists_vars.append(alloc, v);
            }
        }
    }

    for (0..num_clauses) |_| {
        // Model-B clause: 1 or 2 universal literals + 2 existential literals (at least 1 inner to universals)
        var lits: [4]Lit = undefined;
        var len: usize = 0;

        if (forall_vars.items.len > 0) {
            const u = forall_vars.items[rng.range(@intCast(forall_vars.items.len))];
            lits[len] = types.makeLit(u, (rng.next() & 1) != 0);
            len += 1;
        }
        // Pick 2 distinct existential literals, with at least one from the innermost block
        const inner_start = (n_blocks - 1) * vars_per_block;
        const e1: Var = inner_start + rng.range(vars_per_block);
        lits[len] = types.makeLit(e1, (rng.next() & 1) != 0);
        len += 1;

        var e2 = exists_vars.items[rng.range(@intCast(exists_vars.items.len))];
        if (e2 == e1) {
            e2 = exists_vars.items[(rng.range(@intCast(exists_vars.items.len)) + 1) % exists_vars.items.len];
        }
        if (e2 != e1) {
            lits[len] = types.makeLit(e2, (rng.next() & 1) != 0);
            len += 1;
        }

        // Occasionally add a 4th literal
        if ((rng.next() % 3) == 0 and total_vars > 4) {
            const v3 = rng.range(total_vars);
            var dup = false;
            for (lits[0..len]) |prev| {
                if (types.litVar(prev) == v3) dup = true;
            }
            if (!dup) {
                lits[len] = types.makeLit(v3, (rng.next() & 1) != 0);
                len += 1;
            }
        }

        try b.addClause(lits[0..len]);
    }

    return b.finish(verify_exact, null);
}

pub fn buildBenchmarkSuite(alloc: std.mem.Allocator) ![]QbfFormula {
    var suite: std.ArrayListUnmanaged(QbfFormula) = .empty;

    // 1. Exact-oracle verified Q-Parity (TRUE & FALSE) + larger Q-Parity chains
    try suite.append(alloc, try buildQParity(alloc, 5, false, true));
    try suite.append(alloc, try buildQParity(alloc, 5, true, true));
    try suite.append(alloc, try buildQParity(alloc, 8, false, false));
    try suite.append(alloc, try buildQParity(alloc, 8, true, false));
    try suite.append(alloc, try buildQParity(alloc, 10, false, false));
    try suite.append(alloc, try buildQParity(alloc, 10, true, false));

    // 2. KBKF Multi-Alternation Q-Resolution Formulas (TRUE & FALSE, up to 23 quantifier blocks!)
    try suite.append(alloc, try buildKbkf(alloc, 3, false, true));
    try suite.append(alloc, try buildKbkf(alloc, 3, true, true));
    try suite.append(alloc, try buildKbkf(alloc, 6, false, false));
    try suite.append(alloc, try buildKbkf(alloc, 6, true, false));
    try suite.append(alloc, try buildKbkf(alloc, 9, false, false));
    try suite.append(alloc, try buildKbkf(alloc, 9, true, false));
    try suite.append(alloc, try buildKbkf(alloc, 11, false, false));
    try suite.append(alloc, try buildKbkf(alloc, 11, true, false));

    // 3. Two-Player Positional Strategy Games (4-ply alternating E-A-E-A-E)
    try suite.append(alloc, try buildTwoPlayerGame(alloc, 0x1234_5678_9abc_def0, 2, true));
    try suite.append(alloc, try buildTwoPlayerGame(alloc, 0xfeed_face_cafe_beef, 3, true));
    try suite.append(alloc, try buildTwoPlayerGame(alloc, 0x0102_0304_0506_0708, 6, false));
    try suite.append(alloc, try buildTwoPlayerGame(alloc, 0x8765_4321_abcd_ef01, 8, false));
    try suite.append(alloc, try buildTwoPlayerGame(alloc, 0x3141_5926_5358_9793, 9, false));

    // 4. Multi-Cone Circuit Synthesis (tests D_rrs dependency scheme pruning!)
    try suite.append(alloc, try buildCircuitSynthesis(alloc, 2, true, 0xaaaa_bbbb_cccc_dddd, true));
    try suite.append(alloc, try buildCircuitSynthesis(alloc, 2, false, 0x1111_3333_5555_7777, true));
    try suite.append(alloc, try buildCircuitSynthesis(alloc, 8, true, 0x9999_8888_7777_6666, false));
    try suite.append(alloc, try buildCircuitSynthesis(alloc, 8, false, 0x2468_ace0_1357_9bdf, false));
    try suite.append(alloc, try buildCircuitSynthesis(alloc, 12, true, 0x55aa_33cc_0f0f_f0f0, false));
    try suite.append(alloc, try buildCircuitSynthesis(alloc, 12, false, 0xdead_beef_0123_4567, false));

    // 5. Random Structured Model-B k-QBF Instances (exact-verified small + larger 4-block/5-block)
    for (0..18) |idx| {
        const seed: u64 = 0x517c_c1b7_2722_0a95 +% @as(u64, @intCast(idx)) *% 0x9e37_79b9_7f4a_7c15;
        if (idx < 6) {
            try suite.append(alloc, try buildRandomQbf(alloc, 3, 4, 24 + @as(u32, @intCast(idx)) * 2, seed, true));
        } else if (idx < 12) {
            try suite.append(alloc, try buildRandomQbf(alloc, 4, 6, 72 + @as(u32, @intCast(idx - 6)) * 5, seed, false));
        } else {
            try suite.append(alloc, try buildRandomQbf(alloc, 5, 5, 84 + @as(u32, @intCast(idx - 12)) * 6, seed, false));
        }
    }

    return suite.items;
}
