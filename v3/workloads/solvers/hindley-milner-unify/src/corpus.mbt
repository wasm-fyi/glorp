// ============================================================================
// ML Expression Corpus (Polymorphism, Combinators, Rec, Occurs-Check Cases)
// ============================================================================

///|
fn lam(p : String, b : Expr) -> Expr {
  ELam(p, b)
}

///|
fn app(f : Expr, a : Expr) -> Expr {
  EApp(f, a)
}

///|
fn app2(f : Expr, a : Expr, b : Expr) -> Expr {
  EApp(EApp(f, a), b)
}

///|
fn v(s : String) -> Expr {
  EVar(s)
}

///|
pub fn build_valid_programs() -> Array[Expr] {
  let progs : Array[Expr] = []

  // 1. S, K, I combinators & S K K = id
  // let s = \x y z -> (x z) (y z) in let k = \x y -> x in s k k
  let s_comb = lam("x", lam("y", lam("z", app2(v("x"), v("z"), app(v("y"), v("z"))))))
  let k_comb = lam("x", lam("y", v("x")))
  progs.push(ELet("s", s_comb, ELet("k", k_comb, app2(v("s"), v("k"), v("k")))))

  // 2. Church numerals: zero, succ, add, mul, church_to_int
  let church_zero = lam("f", lam("x", v("x")))
  let church_succ = lam("n", lam("f", lam("x", app(v("f"), app2(v("n"), v("f"), v("x"))))))
  let church_add = lam("m", lam("n", lam("f", lam("x", app2(v("m"), v("f"), app2(v("n"), v("f"), v("x")))))))
  let church_mul = lam("m", lam("n", lam("f", app(v("m"), app(v("n"), v("f"))))))
  let church_prog = ELet(
    "zero",
    church_zero,
    ELet(
      "succ",
      church_succ,
      ELet(
        "add",
        church_add,
        ELet(
          "mul",
          church_mul,
          ELet(
            "two",
            app(v("succ"), app(v("succ"), v("zero"))),
            ELet(
              "four",
              app2(v("mul"), v("two"), v("two")),
              EPair(
                app2(v("four"), lam("n", EBin(Add, v("n"), EInt(1))), EInt(0)),
                app2(
                  app2(v("add"), v("two"), v("four")),
                  lam("s", EBin(StrCat, v("s"), EStr("!"))),
                  EStr("ok"),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  )
  progs.push(church_prog)

  // 3. Classic Mairson/Kfoury nested let-polymorphism DAG sharing test
  // let pair_dup = \x -> (x, x) in ... 4 nested applications -> 256-leaf polymorphic pair tree
  let mut nested = lam("z", app(v("p3"), v("z")))
  nested = ELet("p3", lam("x", app(v("p2"), app(v("p2"), v("x")))), nested)
  nested = ELet("p2", lam("x", app(v("p1"), app(v("p1"), v("x")))), nested)
  nested = ELet("p1", lam("x", app(v("p0"), app(v("p0"), v("x")))), nested)
  nested = ELet("p0", lam("x", EPair(v("x"), v("x"))), nested)
  progs.push(nested)

  // 4. Polymorphic list reverse, append, quicksort-style partition using letrec
  let append_fn = lam(
    "xs",
    lam(
      "ys",
      EMatchList(
        v("xs"),
        v("ys"),
        "h",
        "t",
        ECons(v("h"), app2(v("append"), v("t"), v("ys"))),
      ),
    ),
  )
  let rev_fn = lam(
    "xs",
    EMatchList(
      v("xs"),
      ENil,
      "h",
      "t",
      app2(v("append"), app(v("rev"), v("t")), ECons(v("h"), ENil)),
    ),
  )
  let qsort_fn = lam(
    "xs",
    EMatchList(
      v("xs"),
      ENil,
      "p",
      "rest",
      ELet(
        "lo",
        app2(v("filter"), lam("y", EBin(Lt, v("y"), v("p"))), v("rest")),
        ELet(
          "hi",
          app2(
            v("filter"),
            lam("y", EIf(EBin(Lt, v("y"), v("p")), EBool(false), EBool(true))),
            v("rest"),
          ),
          app2(
            v("append"),
            app(v("qsort"), v("lo")),
            ECons(v("p"), app(v("qsort"), v("hi"))),
          ),
        ),
      ),
    ),
  )
  let list_prog = ELetRec(
    "append",
    append_fn,
    ELetRec(
      "rev",
      rev_fn,
      ELetRec(
        "qsort",
        qsort_fn,
        EPair(
          app(v("qsort"), ECons(EInt(3), ECons(EInt(1), ECons(EInt(2), ENil)))),
          app(v("rev"), ECons(EStr("a"), ECons(EStr("b"), ENil))),
        ),
      ),
    ),
  )
  progs.push(list_prog)

  // 5. Higher-order polymorphic pipeline: compose, curry, uncurry, zip, foldl, map
  let ho_prog = lam(
    "f",
    lam(
      "g",
      lam(
        "xs",
        lam(
          "ys",
          ELet(
            "pairs",
            app2(v("zip"), v("xs"), v("ys")),
            ELet(
              "mapped",
              app2(v("map"), app(v("uncurry"), v("f")), v("pairs")),
              app2(
                app(v("compose"), v("length")),
                app(v("map"), v("g")),
                v("mapped"),
              ),
            ),
          ),
        ),
      ),
    ),
  )
  progs.push(ho_prog)

  // 6. Recursive tree-like CPS Fibonacci + level-escaping check (lambda captures outer var)
  let escape_prog = lam(
    "x",
    ELet(
      "inner",
      lam("y", EPair(v("x"), v("y"))),
      EPair(app(v("inner"), EInt(42)), app(v("inner"), EBool(true))),
    ),
  )
  progs.push(escape_prog)

  // 7. Polymorphic foldl + zip + arithmetic/boolean ops stress test
  let fold_prog = ELet(
    "sum_pairs",
    lam(
      "ps",
      app2(
        app(v("foldl"), lam("acc", lam("pr", EBin(Add, v("acc"), EBin(Sub, EBin(Mul, EFst(v("pr")), ESnd(v("pr"))), EInt(1)))))),
        EInt(0),
        v("ps"),
      ),
    ),
    EIf(
      EBin(And, EBin(Eq, app(v("sum_pairs"), app2(v("zip"), ECons(EInt(1), ENil), ECons(EInt(2), ENil))), EInt(1)), EBool(true)),
      EInt(1),
      EInt(0),
    ),
  )
  progs.push(fold_prog)

  progs
}

///|
/// Expressions expected to trigger TypeError (OccursCheck, TypeMismatch, UnboundVar)
pub fn build_ill_typed_programs() -> Array[Expr] {
  [
    // 1. Self-application \x -> x x (infinite recursive type -> OccursCheck)
    lam("x", app(v("x"), v("x"))),
    // 2. Y combinator \f -> (\x -> f (x x)) (\x -> f (x x)) (OccursCheck)
    lam(
      "f",
      app(
        lam("x", app(v("f"), app(v("x"), v("x")))),
        lam("x", app(v("f"), app(v("x"), v("x")))),
      ),
    ),
    // 3. Branch mismatch: if true then 1 else "hello" (TypeMismatch)
    EIf(EBool(true), EInt(1), EStr("hello")),
    // 4. Polymorphic escape: let id = \x -> x in (\y -> (y 1, y true)) id (monomorphic param!)
    ELet("apply_both", lam("y", EPair(app(v("y"), EInt(1)), app(v("y"), EBool(true)))), app(v("apply_both"), v("id"))),
    // 5. Unbound identifier (UnboundVar)
    app(v("nonexistent_fn"), EInt(7)),
  ]
}
