// Compilers from Named Lambda Calculus to:
//   1. De Bruijn indexed terms (for capture-avoiding beta-reduction)
//   2. Optimized SKIBC / Turner combinator trees (bracket abstraction)

fn lookup_name(env : Array[String], name : String) -> Int {
  let mut i = env.length() - 1
  let mut idx = 0
  while i >= 0 {
    if env[i] == name {
      return idx
    }
    i = i - 1
    idx = idx + 1
  }
  -1
}

pub fn compile_to_db(term : LambdaTerm, env : Array[String], stats : GenStats) -> DbTerm {
  stats.alloc_nodes = stats.alloc_nodes + 1
  match term {
    LInt(n) => DInt(n)
    LVar(name) => {
      let idx = lookup_name(env, name)
      if idx >= 0 { DVar(idx) } else { DVar(999) }
    }
    LLam(param, body) => {
      env.push(param)
      let db_body = compile_to_db(body, env, stats)
      ignore(env.pop())
      DLam(db_body)
    }
    LApp(f, a) => {
      let df = compile_to_db(f, env, stats)
      let da = compile_to_db(a, env, stats)
      DApp(df, da)
    }
    LLet(name, rhs, body) => {
      // Desugar `let x = rhs in body` -> `(\x. body) rhs`
      let drhs = compile_to_db(rhs, env, stats)
      env.push(name)
      let dbody = compile_to_db(body, env, stats)
      ignore(env.pop())
      DApp(DLam(dbody), drhs)
    }
  }
}

// Intermediate open combinator representation during bracket abstraction
priv enum OpenComb {
  OVar(String)
  OComb(CombTerm)
  OApp(OpenComb, OpenComb)
}

fn contains_var(t : OpenComb, name : String) -> Bool {
  match t {
    OVar(v) => v == name
    OComb(_) => false
    OApp(f, a) => contains_var(f, name) || contains_var(a, name)
  }
}

// Turner's optimized bracket abstraction rules:
//   [x] x         => I
//   [x] e         => K e              (x not free in e)
//   [x] (e x)     => e                (eta-reduction, x not free in e)
//   [x] (e1 e2)   => B e1 ([x] e2)    (x not free in e1)
//   [x] (e1 e2)   => C ([x] e1) e2    (x not free in e2)
//   [x] (e1 e2)   => S ([x] e1) ([x] e2)
// Plus Turner's S', B', C' supercombinator optimizations when nested!
fn opt_app(f : OpenComb, a : OpenComb, stats : GenStats) -> OpenComb {
  stats.alloc_nodes = stats.alloc_nodes + 1
  // Simplify `S (K p) (K q)` -> `K (p q)`
  match (f, a) {
    (OApp(OComb(CS), OApp(OComb(CK), p)), OApp(OComb(CK), q)) =>
      OApp(OComb(CK), OApp(p, q))
    // `S (K p) I` -> `p`
    (OApp(OComb(CS), OApp(OComb(CK), p)), OComb(CI)) => p
    // `S (K p) q` -> `B p q`
    (OApp(OComb(CS), OApp(OComb(CK), p)), q) =>
      OApp(OApp(OComb(CB), p), q)
    // `S p (K q)` -> `C p q`
    (OApp(OComb(CS), p), OApp(OComb(CK), q)) =>
      OApp(OApp(OComb(CC), p), q)
    // `B (p q) r` -> `B' p q r` when p is combinator
    (OApp(OComb(CB), OApp(p, q)), r) =>
      OApp(OApp(OApp(OComb(CBp), p), q), r)
    // `C (B p q) r` -> `C' p q r`
    (OApp(OComb(CC), OApp(OApp(OComb(CB), p), q)), r) =>
      OApp(OApp(OApp(OComb(CCp), p), q), r)
    // `S (B p q) r` -> `S' p q r`
    (OApp(OComb(CS), OApp(OApp(OComb(CB), p), q)), r) =>
      OApp(OApp(OApp(OComb(CSp), p), q), r)
    _ => OApp(f, a)
  }
}

fn abstract_var(name : String, t : OpenComb, stats : GenStats) -> OpenComb {
  stats.alloc_nodes = stats.alloc_nodes + 1
  if !contains_var(t, name) {
    return OApp(OComb(CK), t)
  }
  match t {
    OVar(_) => OComb(CI)
    OComb(_) => OApp(OComb(CK), t)
    OApp(f, a) => {
      // Eta optimization: [x] (f x) -> f if x not in f
      match a {
        OVar(v) if v == name && !contains_var(f, name) => return f
        _ => ()
      }
      let f_has = contains_var(f, name)
      let a_has = contains_var(a, name)
      if !f_has && a_has {
        let aa = abstract_var(name, a, stats)
        opt_app(OApp(OComb(CB), f), aa, stats)
      } else if f_has && !a_has {
        let af = abstract_var(name, f, stats)
        opt_app(OApp(OComb(CC), af), a, stats)
      } else {
        let af = abstract_var(name, f, stats)
        let aa = abstract_var(name, a, stats)
        opt_app(OApp(OComb(CS), af), aa, stats)
      }
    }
  }
}

fn to_open_comb(term : LambdaTerm, stats : GenStats) -> OpenComb {
  stats.alloc_nodes = stats.alloc_nodes + 1
  match term {
    LInt(n) => OComb(CInt(n))
    LVar(v) =>
      if v == "S" {
        OComb(CS)
      } else if v == "K" {
        OComb(CK)
      } else if v == "I" {
        OComb(CI)
      } else if v == "B" {
        OComb(CB)
      } else if v == "C" {
        OComb(CC)
      } else if v == "Y" {
        OComb(CY)
      } else if v == "succ" {
        OComb(CSucc)
      } else if v == "zero" {
        OComb(CZero)
      } else {
        OVar(v)
      }
    LLam(param, body) => {
      let ob = to_open_comb(body, stats)
      abstract_var(param, ob, stats)
    }
    LApp(f, a) => {
      let of = to_open_comb(f, stats)
      let oa = to_open_comb(a, stats)
      OApp(of, oa)
    }
    LLet(name, rhs, body) => {
      let orhs = to_open_comb(rhs, stats)
      let obody = to_open_comb(body, stats)
      let abs = abstract_var(name, obody, stats)
      OApp(abs, orhs)
    }
  }
}

fn close_comb(oc : OpenComb, stats : GenStats) -> CombTerm {
  stats.alloc_nodes = stats.alloc_nodes + 1
  match oc {
    OComb(c) => c
    OVar(_) => CI
    OApp(f, a) => CApp(close_comb(f, stats), close_comb(a, stats))
  }
}

pub fn compile_to_combinators(term : LambdaTerm, stats : GenStats) -> CombTerm {
  let oc = to_open_comb(term, stats)
  close_comb(oc, stats)
}
