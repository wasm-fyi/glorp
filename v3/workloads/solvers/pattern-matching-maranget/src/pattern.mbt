// Algebraic Data Type signatures, Patterns, Terms, and Naive Reference Evaluator

priv struct TypeSig {
  // arities[ctor_tag] = arity of constructor; empty array => open integer type
  arities : Array[Int]
}

priv enum Pat {
  PWild
  PCtor(Int, Int, Array[Pat]) // (type_id, ctor_tag, subpats)
  POr(Pat, Pat)
  PInt(Int)
}

priv enum Term {
  TCtor(Int, Int, Array[Term]) // (type_id, ctor_tag, subterms)
  TInt(Int)
}

priv struct Occ {
  path : Array[Int]
}

fn occ_child(occ : Occ, idx : Int) -> Occ {
  let p = occ.path.copy()
  p.push(idx)
  { path: p }
}

fn get_subterm(roots : Array[Term], occ : Occ) -> Term {
  let mut cur = roots[occ.path[0]]
  for i = 1; i < occ.path.length(); i = i + 1 {
    match cur {
      TCtor(_, _, args) => cur = args[occ.path[i]]
      TInt(_) => panic()
    }
  }
  cur
}

fn pat_matches_term(pat : Pat, term : Term) -> Bool {
  match pat {
    PWild => true
    POr(a, b) => pat_matches_term(a, term) || pat_matches_term(b, term)
    PInt(n) =>
      match term {
        TInt(m) => n == m
        _ => false
      }
    PCtor(tid, tag, subpats) =>
      match term {
        TCtor(tid2, tag2, args) => {
          if tid != tid2 || tag != tag2 || subpats.length() != args.length() {
            return false
          }
          for i = 0; i < subpats.length(); i = i + 1 {
            if !pat_matches_term(subpats[i], args[i]) {
              return false
            }
          }
          true
        }
        _ => false
      }
  }
}

fn eval_naive(rows : Array[(Array[Pat], Int)], terms : Array[Term]) -> Int {
  for r = 0; r < rows.length(); r = r + 1 {
    let (pats, action) = rows[r]
    let mut ok = true
    for c = 0; c < pats.length(); c = c + 1 {
      if !pat_matches_term(pats[c], terms[c]) {
        ok = false
        break
      }
    }
    if ok {
      return action
    }
  }
  -1
}

// Type IDs used across suites
let ty_color : Int = 0   // Red=0(), Black=1()
let ty_rbt : Int = 1     // Empty=0(), Node=4(Color, RBT, Int, RBT)
let ty_expr : Int = 2    // Lit=1(Int), Add=2(Expr, Expr), Mul=2(Expr, Expr), Neg=1(Expr)
let ty_list : Int = 3    // Nil=0(), Cons=2(Option, List)
let ty_opt : Int = 4     // None=0(), Some=1(Expr)
let ty_bool3 : Int = 5   // BFalse=0(), BTrue=0(), BVar=1(Int)

fn build_type_sigs() -> Array[TypeSig] {
  [
    { arities: [0, 0] },          // 0: Color
    { arities: [0, 4] },          // 1: RBTree
    { arities: [1, 2, 2, 1] },    // 2: Expr
    { arities: [0, 2] },          // 3: List
    { arities: [0, 1] },          // 4: Option
    { arities: [0, 0, 1] },       // 5: Bool3
  ]
}
