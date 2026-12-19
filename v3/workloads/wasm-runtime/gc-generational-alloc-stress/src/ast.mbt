// Core ASTs for named lambda calculus, De Bruijn terms, SKIBC combinator graphs,
// and first-order Equational Term Rewriting Systems (TRS) on WasmGC.

pub enum LambdaTerm {
  LVar(String)
  LLam(String, LambdaTerm)
  LApp(LambdaTerm, LambdaTerm)
  LLet(String, LambdaTerm, LambdaTerm)
  LInt(Int)
}

pub enum DbTerm {
  DVar(Int)
  DLam(DbTerm)
  DApp(DbTerm, DbTerm)
  DInt(Int)
}

pub enum CombTerm {
  CS
  CK
  CI
  CB
  CC
  CSp
  CBp
  CCp
  CY
  CSucc
  CZero
  CInt(Int)
  CApp(CombTerm, CombTerm)
  // Mutable indirection cell to exercise write barriers when mutating older nodes
  CShare(Ref[CombTerm])
}

pub enum RewriteTerm {
  RVar(Int)
  RConst(Int)
  RFun(String, Array[RewriteTerm])
}

pub struct RewriteRule {
  name : String
  lhs : RewriteTerm
  rhs : RewriteTerm
}

pub struct GenStats {
  mut alloc_nodes : Int
  mut comb_steps : Int
  mut beta_steps : Int
  mut trs_steps : Int
  mut tenured_hits : Int
  mut nursery_sweeps : Int
}

pub fn GenStats::new() -> GenStats {
  {
    alloc_nodes: 0,
    comb_steps: 0,
    beta_steps: 0,
    trs_steps: 0,
    tenured_hits: 0,
    nursery_sweeps: 0,
  }
}

pub fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

pub fn hash_str64(s : String) -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL
  for ch in s {
    h = mix64(h, ch.to_int().to_uint64())
  }
  h
}

pub fn hash_db(t : DbTerm, depth : Int) -> UInt64 {
  if depth > 64 {
    return 0x9e3779b97f4a7c15UL
  }
  match t {
    DVar(i) => mix64(0x11UL, i.to_uint64())
    DInt(n) => mix64(0x22UL, n.to_uint64())
    DLam(body) => mix64(0x33UL, hash_db(body, depth + 1))
    DApp(f, a) => {
      let hf = hash_db(f, depth + 1)
      let ha = hash_db(a, depth + 1)
      mix64(mix64(0x44UL, hf), ha)
    }
  }
}

pub fn hash_comb(t : CombTerm, depth : Int) -> UInt64 {
  if depth > 64 {
    return 0x517cc1b727220a95UL
  }
  match t {
    CS => 0x101UL
    CK => 0x102UL
    CI => 0x103UL
    CB => 0x104UL
    CC => 0x105UL
    CSp => 0x106UL
    CBp => 0x107UL
    CCp => 0x108UL
    CY => 0x109UL
    CSucc => 0x10aUL
    CZero => 0x10bUL
    CInt(n) => mix64(0x10cUL, n.to_uint64())
    CApp(f, a) => {
      let hf = hash_comb(f, depth + 1)
      let ha = hash_comb(a, depth + 1)
      mix64(mix64(0x10dUL, hf), ha)
    }
    CShare(cell) => mix64(0x10eUL, hash_comb(cell.val, depth + 1))
  }
}

pub fn hash_trs(t : RewriteTerm, depth : Int) -> UInt64 {
  if depth > 64 {
    return 0x6a09e667f3bcc908UL
  }
  match t {
    RVar(v) => mix64(0x201UL, v.to_uint64())
    RConst(c) => mix64(0x202UL, c.to_uint64())
    RFun(name, args) => {
      let mut h = mix64(0x203UL, hash_str64(name))
      h = mix64(h, args.length().to_uint64())
      for i = 0; i < args.length(); i = i + 1 {
        h = mix64(h, hash_trs(args[i], depth + 1))
      }
      h
    }
  }
}

pub fn trs_size(t : RewriteTerm) -> Int {
  match t {
    RVar(_) | RConst(_) => 1
    RFun(_, args) => {
      let mut s = 1
      for i = 0; i < args.length(); i = i + 1 {
        s = s + trs_size(args[i])
      }
      s
    }
  }
}

pub fn trs_eq(a : RewriteTerm, b : RewriteTerm) -> Bool {
  match (a, b) {
    (RVar(x), RVar(y)) => x == y
    (RConst(x), RConst(y)) => x == y
    (RFun(n1, a1), RFun(n2, a2)) => {
      if n1 != n2 || a1.length() != a2.length() {
        return false
      }
      for i = 0; i < a1.length(); i = i + 1 {
        if !trs_eq(a1[i], a2[i]) {
          return false
        }
      }
      true
    }
    _ => false
  }
}
