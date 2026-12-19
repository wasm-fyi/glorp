use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec::Vec;

#[derive(Copy, Clone, Debug, Default, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct Stamp(pub u32);

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SemTy {
    Int,
    Bool,
    Str,
    Unit,
    Var(u32),       // unification / flexible var
    GenVar(u32),    // quantified scheme var
    Arrow(alloc::boxed::Box<SemTy>, alloc::boxed::Box<SemTy>),
    Tuple(Vec<SemTy>),
    Nominal(Stamp, Vec<SemTy>),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TypeScheme {
    pub quant_count: u32,
    pub body: SemTy,
}

#[derive(Clone, Debug)]
pub struct TypeDeclSem {
    pub stamp: Stamp,
    pub arity: usize,
    pub manifest: Option<(Vec<u32>, SemTy)>, // bound GenVar ids + expansion
}

#[derive(Clone, Debug)]
pub enum SemSig {
    Struct(SemStructSig),
    Functor(SemFunctorSig),
}

#[derive(Clone, Debug, Default)]
pub struct SemStructSig {
    pub stamp: Stamp,
    pub types: BTreeMap<String, TypeDeclSem>,
    pub vals: BTreeMap<String, TypeScheme>,
    pub modules: BTreeMap<String, SemSig>,
}

#[derive(Clone, Debug)]
pub struct SemFunctorSig {
    pub fun_stamp: Stamp,
    pub param_name: String,
    pub arg_sig: Option<alloc::boxed::Box<SemSig>>, // None => generative ()
    pub body_ast: crate::ast::SigExpr,
    pub captured_env_types: BTreeMap<String, SemSig>,
    pub captured_mod_types: BTreeMap<String, SemSig>,
}

#[derive(Clone, Debug)]
pub struct TypeEnv {
    pub next_stamp: u32,
    pub next_uvar: u32,
    pub subst: BTreeMap<u32, SemTy>,
    pub manifest_defs: BTreeMap<Stamp, (Vec<u32>, SemTy)>,
}

impl TypeEnv {
    pub fn new() -> Self {
        Self {
            next_stamp: 100,
            next_uvar: 0,
            subst: BTreeMap::new(),
            manifest_defs: BTreeMap::new(),
        }
    }

    pub fn fresh_stamp(&mut self) -> Stamp {
        let s = Stamp(self.next_stamp);
        self.next_stamp += 1;
        s
    }

    pub fn fresh_uvar(&mut self) -> SemTy {
        let id = self.next_uvar;
        self.next_uvar += 1;
        SemTy::Var(id)
    }

    pub fn zonk(&self, ty: &SemTy) -> SemTy {
        match ty {
            SemTy::Var(id) => {
                if let Some(t) = self.subst.get(id) {
                    self.zonk(t)
                } else {
                    SemTy::Var(*id)
                }
            }
            SemTy::Arrow(a, b) => SemTy::Arrow(
                alloc::boxed::Box::new(self.zonk(a)),
                alloc::boxed::Box::new(self.zonk(b)),
            ),
            SemTy::Tuple(ts) => SemTy::Tuple(ts.iter().map(|t| self.zonk(t)).collect()),
            SemTy::Nominal(s, args) => {
                let zargs: Vec<SemTy> = args.iter().map(|a| self.zonk(a)).collect();
                if let Some((params, body)) = self.manifest_defs.get(s) {
                    if params.len() == zargs.len() {
                        let expanded = subst_gen_vars(body, params, &zargs);
                        return self.zonk(&expanded);
                    }
                }
                SemTy::Nominal(*s, zargs)
            }
            other => other.clone(),
        }
    }

    pub fn unify(&mut self, a: &SemTy, b: &SemTy) -> Result<(), &'static str> {
        let za = self.zonk(a);
        let zb = self.zonk(b);
        match (za, zb) {
            (SemTy::Int, SemTy::Int)
            | (SemTy::Bool, SemTy::Bool)
            | (SemTy::Str, SemTy::Str)
            | (SemTy::Unit, SemTy::Unit) => Ok(()),
            (SemTy::GenVar(x), SemTy::GenVar(y)) if x == y => Ok(()),
            (SemTy::Var(id), t) | (t, SemTy::Var(id)) => {
                if let SemTy::Var(id2) = t {
                    if id == id2 {
                        return Ok(());
                    }
                }
                if occurs_in(id, &t, self) {
                    return Err("occurs check failed");
                }
                self.subst.insert(id, t);
                Ok(())
            }
            (SemTy::Arrow(a1, r1), SemTy::Arrow(a2, r2)) => {
                self.unify(&a1, &a2)?;
                self.unify(&r1, &r2)
            }
            (SemTy::Tuple(xs), SemTy::Tuple(ys)) => {
                if xs.len() != ys.len() {
                    return Err("tuple arity mismatch");
                }
                for (x, y) in xs.iter().zip(ys.iter()) {
                    self.unify(x, y)?;
                }
                Ok(())
            }
            (SemTy::Nominal(s1, args1), SemTy::Nominal(s2, args2)) => {
                if s1 != s2 || args1.len() != args2.len() {
                    return Err("nominal abstract type stamp mismatch");
                }
                for (x, y) in args1.iter().zip(args2.iter()) {
                    self.unify(x, y)?;
                }
                Ok(())
            }
            _ => Err("type mismatch"),
        }
    }

    pub fn instantiate(&mut self, sch: &TypeScheme) -> SemTy {
        let mut vars = Vec::with_capacity(sch.quant_count as usize);
        for _ in 0..sch.quant_count {
            vars.push(self.fresh_uvar());
        }
        let ids: Vec<u32> = (0..sch.quant_count).collect();
        subst_gen_vars(&sch.body, &ids, &vars)
    }
}

fn occurs_in(id: u32, ty: &SemTy, env: &TypeEnv) -> bool {
    match env.zonk(ty) {
        SemTy::Var(v) => v == id,
        SemTy::Arrow(a, b) => occurs_in(id, &a, env) || occurs_in(id, &b, env),
        SemTy::Tuple(ts) => ts.iter().any(|t| occurs_in(id, t, env)),
        SemTy::Nominal(_, args) => args.iter().any(|a| occurs_in(id, a, env)),
        _ => false,
    }
}

pub fn subst_gen_vars(ty: &SemTy, ids: &[u32], args: &[SemTy]) -> SemTy {
    match ty {
        SemTy::GenVar(g) => {
            for (i, id) in ids.iter().enumerate() {
                if id == g {
                    return args[i].clone();
                }
            }
            SemTy::GenVar(*g)
        }
        SemTy::Arrow(a, b) => SemTy::Arrow(
            alloc::boxed::Box::new(subst_gen_vars(a, ids, args)),
            alloc::boxed::Box::new(subst_gen_vars(b, ids, args)),
        ),
        SemTy::Tuple(ts) => SemTy::Tuple(ts.iter().map(|t| subst_gen_vars(t, ids, args)).collect()),
        SemTy::Nominal(s, targs) => SemTy::Nominal(
            *s,
            targs.iter().map(|a| subst_gen_vars(a, ids, args)).collect(),
        ),
        other => other.clone(),
    }
}

pub fn remap_stamps_ty(ty: &SemTy, map: &BTreeMap<Stamp, Stamp>) -> SemTy {
    match ty {
        SemTy::Arrow(a, b) => SemTy::Arrow(
            alloc::boxed::Box::new(remap_stamps_ty(a, map)),
            alloc::boxed::Box::new(remap_stamps_ty(b, map)),
        ),
        SemTy::Tuple(ts) => SemTy::Tuple(ts.iter().map(|t| remap_stamps_ty(t, map)).collect()),
        SemTy::Nominal(s, args) => {
            let ns = map.get(s).copied().unwrap_or(*s);
            SemTy::Nominal(ns, args.iter().map(|a| remap_stamps_ty(a, map)).collect())
        }
        other => other.clone(),
    }
}
