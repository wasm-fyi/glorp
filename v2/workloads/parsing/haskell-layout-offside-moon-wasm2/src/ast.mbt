///|
pub enum HsType {
  TyVar(String)
  TyCon(String)
  TyApp(HsType, HsType)
  TyFun(HsType, HsType)
  TyTuple(Array[HsType])
  TyList(HsType)
}

///|
pub enum HsPat {
  PVar(String)
  PWild
  PInt(Int64)
  PStr(String)
  PCon(String, Array[HsPat])
  PInfix(String, HsPat, HsPat)
  PTuple(Array[HsPat])
  PList(Array[HsPat])
  PAs(String, HsPat)
}

///|
pub enum HsStmt {
  BindStmt(HsPat, HsExpr)
  LetStmt(Array[HsDecl])
  ExprStmt(HsExpr)
}

///|
pub struct HsCaseAlt {
  pat : HsPat
  rhs : HsRhs
  wheres : Array[HsDecl]
}

///|
pub enum HsRhs {
  Unguarded(HsExpr)
  Guarded(Array[(Array[HsStmt], HsExpr)])
}

///|
pub enum HsExpr {
  EVar(String)
  ECon(String)
  EInt(Int64)
  EFloat(String)
  EStr(String)
  EChar(Int)
  EApp(HsExpr, HsExpr)
  EInfix(String, HsExpr, HsExpr)
  ELam(Array[HsPat], HsExpr)
  ELet(Array[HsDecl], HsExpr)
  EIf(HsExpr, HsExpr, HsExpr)
  ECase(HsExpr, Array[HsCaseAlt])
  EDo(Array[HsStmt])
  EList(Array[HsExpr])
  EListComp(HsExpr, Array[HsStmt])
  ETuple(Array[HsExpr])
}

///|
pub struct HsDataCtor {
  name : String
  fields : Array[HsType]
}

///|
pub enum HsDecl {
  TypeSig(Array[String], HsType)
  FunBind(String, Array[HsPat], HsRhs, Array[HsDecl])
  PatBind(HsPat, HsRhs, Array[HsDecl])
  DataDecl(String, Array[String], Array[HsDataCtor], Array[String])
  NewtypeDecl(String, Array[String], HsDataCtor)
  TypeAlias(String, Array[String], HsType)
}

///|
pub struct HsModule {
  name : String
  imports : Array[String]
  decls : Array[HsDecl]
}

///|
fn hs_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn hash_str(h : UInt64, s : String) -> UInt64 {
  let mut acc = hs_mix(h, s.length().to_uint64())
  for i = 0; i < s.length(); i = i + 1 {
    acc = hs_mix(acc, s[i].to_int().to_uint64())
  }
  acc
}

///|
fn hash_type(h : UInt64, ty : HsType) -> UInt64 {
  match ty {
    TyVar(s) => hash_str(hs_mix(h, 1UL), s)
    TyCon(s) => hash_str(hs_mix(h, 2UL), s)
    TyApp(a, b) => hash_type(hash_type(hs_mix(h, 3UL), a), b)
    TyFun(a, b) => hash_type(hash_type(hs_mix(h, 4UL), a), b)
    TyTuple(ts) => {
      let mut acc = hs_mix(h, 5UL + ts.length().to_uint64())
      for t in ts {
        acc = hash_type(acc, t)
      }
      acc
    }
    TyList(t) => hash_type(hs_mix(h, 6UL), t)
  }
}

///|
fn hash_pat(h : UInt64, p : HsPat) -> UInt64 {
  match p {
    PVar(s) => hash_str(hs_mix(h, 10UL), s)
    PWild => hs_mix(h, 11UL)
    PInt(v) => hs_mix(hs_mix(h, 12UL), v.reinterpret_as_uint64())
    PStr(s) => hash_str(hs_mix(h, 13UL), s)
    PCon(c, ps) => {
      let mut acc = hash_str(hs_mix(h, 14UL), c)
      for sub in ps {
        acc = hash_pat(acc, sub)
      }
      acc
    }
    PInfix(op, l, r) => hash_pat(hash_pat(hash_str(hs_mix(h, 15UL), op), l), r)
    PTuple(ps) => {
      let mut acc = hs_mix(h, 16UL)
      for sub in ps {
        acc = hash_pat(acc, sub)
      }
      acc
    }
    PList(ps) => {
      let mut acc = hs_mix(h, 17UL)
      for sub in ps {
        acc = hash_pat(acc, sub)
      }
      acc
    }
    PAs(n, sub) => hash_pat(hash_str(hs_mix(h, 18UL), n), sub)
  }
}

///|
fn hash_stmt(h : UInt64, st : HsStmt) -> UInt64 {
  match st {
    BindStmt(p, e) => hash_expr(hash_pat(hs_mix(h, 20UL), p), e)
    LetStmt(ds) => {
      let mut acc = hs_mix(h, 21UL)
      for d in ds {
        acc = hash_decl(acc, d)
      }
      acc
    }
    ExprStmt(e) => hash_expr(hs_mix(h, 22UL), e)
  }
}

///|
fn hash_rhs(h : UInt64, rhs : HsRhs) -> UInt64 {
  match rhs {
    Unguarded(e) => hash_expr(hs_mix(h, 30UL), e)
    Guarded(gs) => {
      let mut acc = hs_mix(h, 31UL + gs.length().to_uint64())
      for g in gs {
        for q in g.0 {
          acc = hash_stmt(acc, q)
        }
        acc = hash_expr(acc, g.1)
      }
      acc
    }
  }
}

///|
fn hash_expr(h : UInt64, e : HsExpr) -> UInt64 {
  match e {
    EVar(s) => hash_str(hs_mix(h, 40UL), s)
    ECon(s) => hash_str(hs_mix(h, 41UL), s)
    EInt(v) => hs_mix(hs_mix(h, 42UL), v.reinterpret_as_uint64())
    EFloat(s) => hash_str(hs_mix(h, 43UL), s)
    EStr(s) => hash_str(hs_mix(h, 44UL), s)
    EChar(c) => hs_mix(hs_mix(h, 45UL), c.to_uint64())
    EApp(f, a) => hash_expr(hash_expr(hs_mix(h, 46UL), f), a)
    EInfix(op, l, r) => hash_expr(hash_expr(hash_str(hs_mix(h, 47UL), op), l), r)
    ELam(ps, body) => {
      let mut acc = hs_mix(h, 48UL)
      for p in ps {
        acc = hash_pat(acc, p)
      }
      hash_expr(acc, body)
    }
    ELet(ds, body) => {
      let mut acc = hs_mix(h, 49UL)
      for d in ds {
        acc = hash_decl(acc, d)
      }
      hash_expr(acc, body)
    }
    EIf(c, t, f) => hash_expr(hash_expr(hash_expr(hs_mix(h, 50UL), c), t), f)
    ECase(scr, alts) => {
      let mut acc = hash_expr(hs_mix(h, 51UL), scr)
      for alt in alts {
        acc = hash_rhs(hash_pat(acc, alt.pat), alt.rhs)
        for wd in alt.wheres {
          acc = hash_decl(acc, wd)
        }
      }
      acc
    }
    EDo(stmts) => {
      let mut acc = hs_mix(h, 52UL)
      for st in stmts {
        acc = hash_stmt(acc, st)
      }
      acc
    }
    EList(es) => {
      let mut acc = hs_mix(h, 53UL)
      for el in es {
        acc = hash_expr(acc, el)
      }
      acc
    }
    EListComp(body, quals) => {
      let mut acc = hash_expr(hs_mix(h, 54UL), body)
      for q in quals {
        acc = hash_stmt(acc, q)
      }
      acc
    }
    ETuple(es) => {
      let mut acc = hs_mix(h, 55UL)
      for el in es {
        acc = hash_expr(acc, el)
      }
      acc
    }
  }
}

///|
fn hash_decl(h : UInt64, d : HsDecl) -> UInt64 {
  match d {
    TypeSig(names, ty) => {
      let mut acc = hs_mix(h, 60UL)
      for n in names {
        acc = hash_str(acc, n)
      }
      hash_type(acc, ty)
    }
    FunBind(n, ps, rhs, wh) => {
      let mut acc = hash_str(hs_mix(h, 61UL), n)
      for p in ps {
        acc = hash_pat(acc, p)
      }
      acc = hash_rhs(acc, rhs)
      for wd in wh {
        acc = hash_decl(acc, wd)
      }
      acc
    }
    PatBind(p, rhs, wh) => {
      let mut acc = hash_rhs(hash_pat(hs_mix(h, 62UL), p), rhs)
      for wd in wh {
        acc = hash_decl(acc, wd)
      }
      acc
    }
    DataDecl(name, tps, ctors, deriv) => {
      let mut acc = hash_str(hs_mix(h, 63UL), name)
      for tp in tps {
        acc = hash_str(acc, tp)
      }
      for ct in ctors {
        acc = hash_str(acc, ct.name)
        for ft in ct.fields {
          acc = hash_type(acc, ft)
        }
      }
      for dv in deriv {
        acc = hash_str(acc, dv)
      }
      acc
    }
    NewtypeDecl(name, tps, ctor) => {
      let mut acc = hash_str(hs_mix(h, 64UL), name)
      for tp in tps {
        acc = hash_str(acc, tp)
      }
      acc = hash_str(acc, ctor.name)
      for ft in ctor.fields {
        acc = hash_type(acc, ft)
      }
      acc
    }
    TypeAlias(name, tps, ty) => {
      let mut acc = hash_str(hs_mix(h, 65UL), name)
      for tp in tps {
        acc = hash_str(acc, tp)
      }
      hash_type(acc, ty)
    }
  }
}

///|
pub fn hash_module(m : HsModule) -> UInt64 {
  let mut h = 14695981039346656037UL
  h = hash_str(h, m.name)
  for imp in m.imports {
    h = hash_str(h, imp)
  }
  for d in m.decls {
    h = hash_decl(h, d)
  }
  h
}
