// Embedded real-world Lambda Calculus, SKIBC Combinator, and Equational TRS suites.

pub struct LambdaCase {
  name : String
  source : String
  expected_church : Int
}

pub fn get_lambda_suite() -> Array[LambdaCase] {
  let prelude =
    "let zero = \\f x. x in " +
    "let one = \\f x. f x in " +
    "let two = \\f x. f (f x) in " +
    "let three = \\f x. f (f (f x)) in " +
    "let four = \\f x. f (f (f (f x))) in " +
    "let five = \\f x. f (f (f (f (f x)))) in " +
    "let succ = \\n f x. f (n f x) in " +
    "let add = \\m n f x. m f (n f x) in " +
    "let mul = \\m n f. m (n f) in " +
    "let pow = \\b e. e b in " +
    "let pair = \\a b f. f a b in " +
    "let fst = \\p. p (\\a b. a) in " +
    "let snd = \\p. p (\\a b. b) in " +
    "let pred = \\n. fst (n (\\p. pair (snd p) (succ (snd p))) (pair zero zero)) in " +
    "let sub = \\m n. n pred m in "

  [
    {
      name: "church_add_mul",
      source: prelude + "add (mul three four) (mul two five)",
      expected_church: 22,
    },
    {
      name: "church_pow_sub",
      source: prelude + "sub (pow two five) (mul three three)",
      expected_church: 23,
    },
    {
      name: "church_poly",
      source: prelude + "add (pow three three) (sub (mul four five) (add two three))",
      expected_church: 42,
    },
    {
      name: "church_nested_pred",
      source: prelude + "add (sub (pow two four) five) (mul three (pred four))",
      expected_church: 20,
    },
    {
      name: "church_quad",
      source: prelude + "mul (add two three) (add three four)",
      expected_church: 35,
    },
    {
      name: "church_cube_sum",
      source: prelude + "add (pow three three) (pow two four)",
      expected_church: 43,
    },
  ]
}

// Combinator stress expressions (compiled via Turner bracket abstraction and evaluated
// with high-churn spine reduction to generate large numbers of ephemeral CApp nodes)
pub fn get_combinator_suite() -> Array[LambdaCase] {
  let prelude =
    "let c0 = \\f x. x in " +
    "let c1 = \\f x. f x in " +
    "let c2 = \\f x. f (f x) in " +
    "let c3 = \\f x. f (f (f x)) in " +
    "let c4 = \\f x. f (f (f (f x))) in " +
    "let c5 = \\f x. f (f (f (f (f x)))) in " +
    "let add = \\m n f x. m f (n f x) in " +
    "let mul = \\m n f. m (n f) in " +
    "let pow = \\b e. e b in " +
    "let sq = \\n. mul n n in " +
    "let twice = \\f x. f (f x) in "

  [
    {
      name: "comb_pow_3_4",
      source: prelude + "pow c3 c4",
      expected_church: 81,
    },
    {
      name: "comb_pow_2_7",
      source: prelude + "pow c2 (add c3 c4)",
      expected_church: 128,
    },
    {
      name: "comb_sq_add",
      source: prelude + "sq (add (mul c3 c4) c5)",
      expected_church: 289,
    },
    {
      name: "comb_twice_sq",
      source: prelude + "twice sq c3",
      expected_church: 81,
    },
    {
      name: "comb_poly_eval",
      source: prelude + "add (mul c4 (sq c5)) (mul c3 (add c4 c5))",
      expected_church: 127,
    },
    {
      name: "comb_pow_5_3",
      source: prelude + "pow c5 c3",
      expected_church: 125,
    },
  ]
}

// ============================================================================
// Equational TRS Suites
// ============================================================================

pub fn get_diff_rules() -> Array[RewriteRule] {
  [
    // Symbolic differentiation rules
    parse_trs_rule("d_const", "diff(c(N), V) -> 0"),
    parse_trs_rule("d_same", "diff(var(X), X) -> 1"),
    parse_trs_rule("d_add", "diff(add(A, B), V) -> add(diff(A, V), diff(B, V))"),
    parse_trs_rule("d_sub", "diff(sub(A, B), V) -> sub(diff(A, V), diff(B, V))"),
    parse_trs_rule("d_neg", "diff(neg(A), V) -> neg(diff(A, V))"),
    parse_trs_rule(
      "d_mul",
      "diff(mul(A, B), V) -> add(mul(diff(A, V), B), mul(A, diff(B, V)))",
    ),
    parse_trs_rule(
      "d_sq",
      "diff(sq(A), V) -> mul(mul(2, A), diff(A, V))",
    ),
    parse_trs_rule(
      "d_cube",
      "diff(cube(A), V) -> mul(mul(3, sq(A)), diff(A, V))",
    ),
    parse_trs_rule("d_sin", "diff(sin(A), V) -> mul(cos(A), diff(A, V))"),
    parse_trs_rule("d_cos", "diff(cos(A), V) -> mul(neg(sin(A)), diff(A, V))"),
    parse_trs_rule("d_exp", "diff(exp(A), V) -> mul(exp(A), diff(A, V))"),
    // Algebraic simplification rules
    parse_trs_rule("add_0l", "add(0, X) -> X"),
    parse_trs_rule("add_0r", "add(X, 0) -> X"),
    parse_trs_rule("sub_0r", "sub(X, 0) -> X"),
    parse_trs_rule("sub_0l", "sub(0, X) -> neg(X)"),
    parse_trs_rule("sub_self", "sub(X, X) -> 0"),
    parse_trs_rule("mul_0l", "mul(0, X) -> 0"),
    parse_trs_rule("mul_0r", "mul(X, 0) -> 0"),
    parse_trs_rule("mul_1l", "mul(1, X) -> X"),
    parse_trs_rule("mul_1r", "mul(X, 1) -> X"),
    parse_trs_rule("neg_neg", "neg(neg(X)) -> X"),
    parse_trs_rule("neg_0", "neg(0) -> 0"),
    parse_trs_rule("mul_neg_l", "mul(neg(A), B) -> neg(mul(A, B))"),
    parse_trs_rule("mul_neg_r", "mul(A, neg(B)) -> neg(mul(A, B))"),
    parse_trs_rule("add_assoc", "add(add(A, B), C) -> add(A, add(B, C))"),
    parse_trs_rule("mul_assoc", "mul(mul(A, B), C) -> mul(A, mul(B, C))"),
    parse_trs_rule("dist_l", "mul(A, add(B, C)) -> add(mul(A, B), mul(A, C))"),
    parse_trs_rule("dist_r", "mul(add(A, B), C) -> add(mul(A, C), mul(B, C))"),
    parse_trs_rule("sq_expand", "sq(X) -> mul(X, X)"),
    parse_trs_rule("cube_expand", "cube(X) -> mul(X, mul(X, X))"),
  ]
}

pub fn get_diff_exprs() -> Array[RewriteTerm] {
  [
    parse_trs_term("diff(diff(mul(cube(var(x)), sin(sq(var(x)))), x), x)"),
    parse_trs_term("diff(diff(add(mul(sq(var(x)), exp(var(x))), cos(mul(var(x), var(x)))), x), x)"),
    parse_trs_term("diff(diff(mul(add(var(x), c(3)), mul(sq(var(x)), sub(var(x), c(1)))), x), x)"),
    parse_trs_term("diff(mul(exp(sq(var(x))), add(sin(var(x)), cos(cube(var(x))))), x)"),
  ]
}

pub fn get_cnf_rules() -> Array[RewriteRule] {
  [
    parse_trs_rule("not_t", "not(tt) -> ff"),
    parse_trs_rule("not_f", "not(ff) -> tt"),
    parse_trs_rule("not_not", "not(not(X)) -> X"),
    parse_trs_rule("dm_and", "not(and(X, Y)) -> or(not(X), not(Y))"),
    parse_trs_rule("dm_or", "not(or(X, Y)) -> and(not(X), not(Y))"),
    parse_trs_rule("imp", "imp(X, Y) -> or(not(X), Y)"),
    parse_trs_rule("iff", "iff(X, Y) -> and(or(not(X), Y), or(not(Y), X))"),
    parse_trs_rule("xor", "xor(X, Y) -> and(or(X, Y), or(not(X), not(Y)))"),
    parse_trs_rule("and_t_l", "and(tt, X) -> X"),
    parse_trs_rule("and_t_r", "and(X, tt) -> X"),
    parse_trs_rule("and_f_l", "and(ff, X) -> ff"),
    parse_trs_rule("and_f_r", "and(X, ff) -> ff"),
    parse_trs_rule("or_f_l", "or(ff, X) -> X"),
    parse_trs_rule("or_f_r", "or(X, ff) -> X"),
    parse_trs_rule("or_t_l", "or(tt, X) -> tt"),
    parse_trs_rule("or_t_r", "or(X, tt) -> tt"),
    parse_trs_rule("and_idem", "and(X, X) -> X"),
    parse_trs_rule("or_idem", "or(X, X) -> X"),
    parse_trs_rule("dist_or_l", "or(X, and(Y, Z)) -> and(or(X, Y), or(X, Z))"),
    parse_trs_rule("dist_or_r", "or(and(X, Y), Z) -> and(or(X, Z), or(Y, Z))"),
    parse_trs_rule("and_assoc", "and(and(X, Y), Z) -> and(X, and(Y, Z))"),
    parse_trs_rule("or_assoc", "or(or(X, Y), Z) -> or(X, or(Y, Z))"),
  ]
}

pub fn get_cnf_exprs() -> Array[RewriteTerm] {
  [
    parse_trs_term("not(imp(and(p, q), or(xor(r, s), iff(p, r))))"),
    parse_trs_term("iff(imp(p, or(q, r)), and(xor(q, s), not(imp(r, p))))"),
    parse_trs_term("or(and(not(imp(p, q)), xor(r, s)), and(iff(p, r), not(or(q, s))))"),
  ]
}

pub fn get_group_rules() -> Array[RewriteRule] {
  [
    // Knuth-Bendix completed free group TRS
    parse_trs_rule("mul_el", "m(e, X) -> X"),
    parse_trs_rule("mul_er", "m(X, e) -> X"),
    parse_trs_rule("inv_e", "inv(e) -> e"),
    parse_trs_rule("inv_inv", "inv(inv(X)) -> X"),
    parse_trs_rule("inv_l", "m(inv(X), X) -> e"),
    parse_trs_rule("inv_r", "m(X, inv(X)) -> e"),
    parse_trs_rule("inv_mul", "inv(m(X, Y)) -> m(inv(Y), inv(X))"),
    parse_trs_rule("assoc", "m(m(X, Y), Z) -> m(X, m(Y, Z))"),
    parse_trs_rule("cancel_l", "m(inv(X), m(X, Y)) -> Y"),
    parse_trs_rule("cancel_r", "m(X, m(inv(X), Y)) -> Y"),
    parse_trs_rule("comm_exp", "comm(X, Y) -> m(m(X, Y), m(inv(X), inv(Y)))"),
    parse_trs_rule("conj_exp", "conj(X, Y) -> m(m(Y, X), inv(Y))"),
  ]
}

pub fn get_group_exprs() -> Array[RewriteTerm] {
  [
    parse_trs_term("m(conj(comm(a, b), c), inv(conj(comm(a, b), c)))"),
    parse_trs_term("m(conj(m(a, b), comm(b, c)), m(inv(comm(b, c)), inv(b)))"),
    parse_trs_term("m(comm(m(a, b), c), inv(m(c, inv(c))))"),
    parse_trs_term("conj(m(comm(a, b), comm(b, a)), m(a, inv(b)))"),
  ]
}

pub fn get_peano_tree_rules() -> Array[RewriteRule] {
  [
    // Peano arithmetic + binary tree mirror/flatten TRS
    parse_trs_rule("padd_0", "padd(z, Y) -> Y"),
    parse_trs_rule("padd_s", "padd(s(X), Y) -> s(padd(X, Y))"),
    parse_trs_rule("pmul_0", "pmul(z, Y) -> z"),
    parse_trs_rule("pmul_s", "pmul(s(X), Y) -> padd(Y, pmul(X, Y))"),
    parse_trs_rule("mirror_leaf", "mirror(leaf(X)) -> leaf(X)"),
    parse_trs_rule("mirror_node", "mirror(node(L, R)) -> node(mirror(R), mirror(L))"),
    parse_trs_rule("mirror_idem", "mirror(mirror(T)) -> T"),
    parse_trs_rule("rot_left", "node(node(A, B), C) -> node(A, node(B, C))"),
    parse_trs_rule("sum_leaf", "tsum(leaf(X)) -> X"),
    parse_trs_rule("sum_node", "tsum(node(L, R)) -> padd(tsum(L), tsum(R))"),
  ]
}

// Procedurally synthesize a balanced binary tree of Peano numerals for high nursery churn
pub fn build_peano_num(n : Int, stats : GenStats) -> RewriteTerm {
  let mut t : RewriteTerm = RFun("z", [])
  stats.alloc_nodes = stats.alloc_nodes + 1
  for _i = 0; _i < n; _i = _i + 1 {
    t = RFun("s", [t])
    stats.alloc_nodes = stats.alloc_nodes + 1
  }
  t
}

pub fn build_peano_tree(depth : Int, seed : Int, stats : GenStats) -> RewriteTerm {
  stats.alloc_nodes = stats.alloc_nodes + 1
  if depth <= 0 {
    let val = (seed % 5) + 1
    return RFun("leaf", [build_peano_num(val, stats)])
  }
  let left = build_peano_tree(depth - 1, seed * 3 + 1, stats)
  let right = build_peano_tree(depth - 1, seed * 5 + 2, stats)
  RFun("node", [left, right])
}
