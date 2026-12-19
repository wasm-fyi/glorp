// Pattern matching benchmark suites & deterministic Term generators

fn p_red() -> Pat { PCtor(ty_color, 0, []) }
fn p_black() -> Pat { PCtor(ty_color, 1, []) }
fn p_empty() -> Pat { PCtor(ty_rbt, 0, []) }
fn p_node(c : Pat, l : Pat, k : Pat, r : Pat) -> Pat { PCtor(ty_rbt, 1, [c, l, k, r]) }

fn p_lit(n : Int) -> Pat { PCtor(ty_expr, 0, [PInt(n)]) }
fn p_lit_any() -> Pat { PCtor(ty_expr, 0, [PWild]) }
fn p_add(a : Pat, b : Pat) -> Pat { PCtor(ty_expr, 1, [a, b]) }
fn p_mul(a : Pat, b : Pat) -> Pat { PCtor(ty_expr, 2, [a, b]) }
fn p_neg(a : Pat) -> Pat { PCtor(ty_expr, 3, [a]) }

fn p_nil() -> Pat { PCtor(ty_list, 0, []) }
fn p_cons(h : Pat, t : Pat) -> Pat { PCtor(ty_list, 1, [h, t]) }
fn p_none() -> Pat { PCtor(ty_opt, 0, []) }
fn p_some(x : Pat) -> Pat { PCtor(ty_opt, 1, [x]) }

fn p_bf() -> Pat { PCtor(ty_bool3, 0, []) }
fn p_bt() -> Pat { PCtor(ty_bool3, 1, []) }
fn p_bv() -> Pat { PCtor(ty_bool3, 2, [PWild]) }

// Suite 1: Okasaki Red-Black Tree balance (exhaustive, 0 useless)
fn suite_rbt_balance_complete() -> (Array[(Array[Pat], Int)], Int) {
  let rows : Array[(Array[Pat], Int)] = [
    ([p_black(), p_node(p_red(), p_node(p_red(), PWild, PWild, PWild), PWild, PWild), PWild, PWild], 1),
    ([p_black(), p_node(p_red(), PWild, PWild, p_node(p_red(), PWild, PWild, PWild)), PWild, PWild], 2),
    ([p_black(), PWild, PWild, p_node(p_red(), p_node(p_red(), PWild, PWild, PWild), PWild, PWild)], 3),
    ([p_black(), PWild, PWild, p_node(p_red(), PWild, PWild, p_node(p_red(), PWild, PWild, PWild))], 4),
    ([PWild, PWild, PWild, PWild], 5),
  ]
  (rows, 4)
}

// Suite 2: Incomplete Red-Black Tree color-dispatch (missing Black(_, _, _) right-child Red-Left case)
fn suite_rbt_incomplete() -> (Array[(Array[Pat], Int)], Int) {
  let rows : Array[(Array[Pat], Int)] = [
    ([p_red(), PWild, PWild, PWild], 10),
    ([p_black(), p_node(p_red(), PWild, PWild, PWild), PWild, PWild], 11),
    ([p_black(), p_empty(), PWild, p_empty()], 12),
    ([p_black(), p_node(p_black(), PWild, PWild, PWild), PWild, p_empty()], 13),
    ([p_black(), PWild, PWild, p_node(p_black(), PWild, PWild, PWild)], 14),
    // Missing: Black, (Empty | Node(Black,...)), _, Node(Red, ...)
  ]
  (rows, 4)
}

// Suite 3: Algebraic Expr optimizer with Or-patterns & intentional redundant clauses
fn suite_expr_simplify() -> (Array[(Array[Pat], Int)], Int) {
  let rows : Array[(Array[Pat], Int)] = [
    ([p_add(p_lit(0), PWild)], 100),
    ([p_add(PWild, p_lit(0))], 101),
    ([p_add(p_lit(0), p_lit(0))], 102), // REDUNDANT: shadowed by clause 0 & 1
    ([POr(p_mul(p_lit(0), PWild), p_mul(PWild, p_lit(0)))], 103),
    ([p_mul(p_lit(1), PWild)], 104),
    ([p_mul(PWild, p_lit(1))], 105),
    ([p_mul(p_lit(0), p_lit(1))], 106), // REDUNDANT: shadowed by clause 3 & 5
    ([p_neg(p_neg(PWild))], 107),
    ([p_neg(p_lit_any())], 108),
    ([p_add(p_lit_any(), p_lit_any())], 109),
    ([p_mul(p_lit_any(), p_lit_any())], 110),
    ([PWild], 111),
  ]
  (rows, 1)
}

// Suite 4: Nested List[Option[Expr]] pattern match
fn suite_list_option_expr() -> (Array[(Array[Pat], Int)], Int) {
  let rows : Array[(Array[Pat], Int)] = [
    ([p_nil()], 200),
    ([p_cons(p_none(), p_nil())], 201),
    ([p_cons(p_none(), p_cons(p_none(), PWild))], 202),
    ([p_cons(p_some(p_lit(0)), PWild)], 203),
    ([p_cons(p_some(p_add(PWild, PWild)), p_nil())], 204),
    ([p_cons(p_some(p_mul(p_lit(1), PWild)), PWild)], 205),
    ([p_cons(p_some(PWild), p_cons(p_some(PWild), PWild))], 206),
    ([p_cons(PWild, PWild)], 207),
  ]
  (rows, 1)
}

// Suite 5: 3-way Boolean logic simplifier (exercises Maranget column selection heuristic)
fn suite_bool3_gate() -> (Array[(Array[Pat], Int)], Int) {
  let rows : Array[(Array[Pat], Int)] = [
    ([PWild, p_bf(), p_bf()], 300),
    ([p_bf(), PWild, p_bt()], 301),
    ([p_bt(), p_bt(), PWild], 302),
    ([p_bv(), p_bv(), p_bf()], 303),
    ([p_bt(), p_bv(), p_bt()], 304),
    ([p_bf(), p_bt(), p_bv()], 305),
    ([PWild, p_bt(), p_bv()], 306),
    ([PWild, PWild, PWild], 307),
  ]
  (rows, 3)
}

// Deterministic term generator for cross-checking DecisionTree vs Naive evaluator
fn next_rng(s : UInt64) -> UInt64 {
  let mut x = s + 0x9e3779b97f4a7c15UL
  x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL
  x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL
  x ^ (x >> 31)
}

fn gen_color(rng : Ref[UInt64]) -> Term {
  rng.val = next_rng(rng.val)
  TCtor(ty_color, (rng.val & 1UL).to_int(), [])
}

fn gen_rbt(rng : Ref[UInt64], depth : Int) -> Term {
  rng.val = next_rng(rng.val)
  if depth <= 0 || (rng.val % 4UL) == 0UL {
    TCtor(ty_rbt, 0, [])
  } else {
    let c = gen_color(rng)
    let l = gen_rbt(rng, depth - 1)
    rng.val = next_rng(rng.val)
    let k = TInt((rng.val % 10UL).to_int())
    let r = gen_rbt(rng, depth - 1)
    TCtor(ty_rbt, 1, [c, l, k, r])
  }
}

fn gen_expr(rng : Ref[UInt64], depth : Int) -> Term {
  rng.val = next_rng(rng.val)
  if depth <= 0 || (rng.val % 3UL) == 0UL {
    rng.val = next_rng(rng.val)
    let v = (rng.val % 4UL).to_int() // 0, 1, 2, 3
    TCtor(ty_expr, 0, [TInt(v)])
  } else {
    let tag = (rng.val % 3UL).to_int() + 1
    match tag {
      1 => TCtor(ty_expr, 1, [gen_expr(rng, depth - 1), gen_expr(rng, depth - 1)])
      2 => TCtor(ty_expr, 2, [gen_expr(rng, depth - 1), gen_expr(rng, depth - 1)])
      _ => TCtor(ty_expr, 3, [gen_expr(rng, depth - 1)])
    }
  }
}

fn gen_opt_expr(rng : Ref[UInt64]) -> Term {
  rng.val = next_rng(rng.val)
  if (rng.val % 3UL) == 0UL {
    TCtor(ty_opt, 0, [])
  } else {
    TCtor(ty_opt, 1, [gen_expr(rng, 2)])
  }
}

fn gen_list_opt(rng : Ref[UInt64], depth : Int) -> Term {
  rng.val = next_rng(rng.val)
  if depth <= 0 || (rng.val % 4UL) == 0UL {
    TCtor(ty_list, 0, [])
  } else {
    TCtor(ty_list, 1, [gen_opt_expr(rng), gen_list_opt(rng, depth - 1)])
  }
}

fn gen_bool3(rng : Ref[UInt64]) -> Term {
  rng.val = next_rng(rng.val)
  let tag = (rng.val % 3UL).to_int()
  if tag < 2 {
    TCtor(ty_bool3, tag, [])
  } else {
    TCtor(ty_bool3, 2, [TInt((rng.val % 5UL).to_int())])
  }
}
