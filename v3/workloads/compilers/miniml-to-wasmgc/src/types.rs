extern crate alloc;

use alloc::boxed::Box;
use alloc::collections::{BTreeMap, BTreeSet};
use alloc::format;
use alloc::string::String;
use alloc::vec::Vec;

use crate::ast::*;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Ty {
    Int,
    Bool,
    Var(u32),
    Arrow(Box<Ty>, Box<Ty>),
    Tuple(Vec<Ty>),
    Adt(String, Vec<Ty>),
}

#[derive(Debug, Clone)]
pub struct Scheme {
    pub vars: Vec<u32>,
    pub ty: Ty,
}

#[derive(Debug, Clone)]
pub struct CtorInfo {
    pub adt_name: String,
    pub ctor_name: String,
    pub tag: u32,
    pub type_params: Vec<String>,
    pub field_types: Vec<TypeExpr>,
    pub total_ctors: usize,
}

#[derive(Debug, Clone)]
pub struct AdtInfo {
    pub name: String,
    pub type_params: Vec<String>,
    pub ctors: Vec<CtorInfo>,
}

#[derive(Debug, Clone)]
pub struct TypedProgram {
    pub adts: Vec<AdtInfo>,
    pub ctors: BTreeMap<String, CtorInfo>,
    pub expr: TypedExpr,
    pub main_ty: Ty,
    pub inferred_schemes: Vec<(String, Ty)>,
    pub unifications: usize,
}

#[derive(Debug, Clone)]
pub struct TypedArm {
    pub pat: Pat,
    pub body: TypedExpr,
}

#[derive(Debug, Clone)]
pub struct TypedExpr {
    pub ty: Ty,
    pub kind: TypedExprKind,
}

#[derive(Debug, Clone)]
pub enum TypedExprKind {
    Int(i32),
    Bool(bool),
    Var(String),
    Fun(String, Box<TypedExpr>),
    App(Box<TypedExpr>, Box<TypedExpr>),
    Let {
        name: String,
        rhs: Box<TypedExpr>,
        body: Box<TypedExpr>,
    },
    LetRec {
        name: String,
        param: String,
        rhs: Box<TypedExpr>,
        body: Box<TypedExpr>,
    },
    If {
        cond: Box<TypedExpr>,
        then_br: Box<TypedExpr>,
        else_br: Box<TypedExpr>,
    },
    BinOp {
        op: BinOp,
        lhs: Box<TypedExpr>,
        rhs: Box<TypedExpr>,
    },
    UnOp {
        op: UnOp,
        arg: Box<TypedExpr>,
    },
    Tuple(Vec<TypedExpr>),
    Ctor {
        adt: String,
        ctor: String,
        tag: u32,
        args: Vec<TypedExpr>,
    },
    Match {
        scrutinee: Box<TypedExpr>,
        arms: Vec<TypedArm>,
    },
}

pub struct TypeInfer {
    next_var: u32,
    subst: BTreeMap<u32, Ty>,
    pub adts: Vec<AdtInfo>,
    pub ctors: BTreeMap<String, CtorInfo>,
    pub unifications: usize,
    pub inferred_schemes: Vec<(String, Ty)>,
}

impl TypeInfer {
    pub fn new() -> Self {
        Self {
            next_var: 0,
            subst: BTreeMap::new(),
            adts: Vec::new(),
            ctors: BTreeMap::new(),
            unifications: 0,
            inferred_schemes: Vec::new(),
        }
    }

    fn fresh_var(&mut self) -> Ty {
        let id = self.next_var;
        self.next_var += 1;
        Ty::Var(id)
    }

    pub fn apply(&self, ty: &Ty) -> Ty {
        match ty {
            Ty::Int => Ty::Int,
            Ty::Bool => Ty::Bool,
            Ty::Var(id) => {
                if let Some(t) = self.subst.get(id) {
                    self.apply(t)
                } else {
                    Ty::Var(*id)
                }
            }
            Ty::Arrow(a, b) => Ty::Arrow(Box::new(self.apply(a)), Box::new(self.apply(b))),
            Ty::Tuple(ts) => Ty::Tuple(ts.iter().map(|t| self.apply(t)).collect()),
            Ty::Adt(name, args) => {
                Ty::Adt(name.clone(), args.iter().map(|t| self.apply(t)).collect())
            }
        }
    }

    fn ftv_ty(&self, ty: &Ty, acc: &mut BTreeSet<u32>) {
        match self.apply(ty) {
            Ty::Int | Ty::Bool => {}
            Ty::Var(id) => {
                acc.insert(id);
            }
            Ty::Arrow(a, b) => {
                self.ftv_ty(&a, acc);
                self.ftv_ty(&b, acc);
            }
            Ty::Tuple(ts) => {
                for t in &ts {
                    self.ftv_ty(t, acc);
                }
            }
            Ty::Adt(_, args) => {
                for t in &args {
                    self.ftv_ty(t, acc);
                }
            }
        }
    }

    fn ftv_env(&self, env: &BTreeMap<String, Scheme>) -> BTreeSet<u32> {
        let mut out = BTreeSet::new();
        for sch in env.values() {
            let mut inner = BTreeSet::new();
            self.ftv_ty(&sch.ty, &mut inner);
            for v in &sch.vars {
                inner.remove(v);
            }
            out.extend(inner);
        }
        out
    }

    fn generalize(&self, env: &BTreeMap<String, Scheme>, ty: &Ty) -> Scheme {
        let mut ty_vars = BTreeSet::new();
        self.ftv_ty(ty, &mut ty_vars);
        let env_vars = self.ftv_env(env);
        let vars: Vec<u32> = ty_vars.difference(&env_vars).copied().collect();
        Scheme {
            vars,
            ty: self.apply(ty),
        }
    }

    fn instantiate(&mut self, sch: &Scheme) -> Ty {
        if sch.vars.is_empty() {
            return self.apply(&sch.ty);
        }
        let mut map = BTreeMap::new();
        for &v in &sch.vars {
            map.insert(v, self.fresh_var());
        }
        self.subst_local(&sch.ty, &map)
    }

    fn subst_local(&self, ty: &Ty, map: &BTreeMap<u32, Ty>) -> Ty {
        match ty {
            Ty::Int => Ty::Int,
            Ty::Bool => Ty::Bool,
            Ty::Var(id) => {
                if let Some(t) = map.get(id) {
                    t.clone()
                } else if let Some(t) = self.subst.get(id) {
                    self.subst_local(t, map)
                } else {
                    Ty::Var(*id)
                }
            }
            Ty::Arrow(a, b) => Ty::Arrow(
                Box::new(self.subst_local(a, map)),
                Box::new(self.subst_local(b, map)),
            ),
            Ty::Tuple(ts) => Ty::Tuple(ts.iter().map(|t| self.subst_local(t, map)).collect()),
            Ty::Adt(n, args) => Ty::Adt(
                n.clone(),
                args.iter().map(|t| self.subst_local(t, map)).collect(),
            ),
        }
    }

    fn occurs(&self, var: u32, ty: &Ty) -> bool {
        match self.apply(ty) {
            Ty::Int | Ty::Bool => false,
            Ty::Var(id) => id == var,
            Ty::Arrow(a, b) => self.occurs(var, &a) || self.occurs(var, &b),
            Ty::Tuple(ts) => ts.iter().any(|t| self.occurs(var, t)),
            Ty::Adt(_, args) => args.iter().any(|t| self.occurs(var, t)),
        }
    }

    fn unify(&mut self, t1: &Ty, t2: &Ty) -> Result<(), String> {
        self.unifications += 1;
        let a = self.apply(t1);
        let b = self.apply(t2);
        match (a, b) {
            (Ty::Int, Ty::Int) | (Ty::Bool, Ty::Bool) => Ok(()),
            (Ty::Var(v1), Ty::Var(v2)) if v1 == v2 => Ok(()),
            (Ty::Var(v), other) | (other, Ty::Var(v)) => {
                if self.occurs(v, &other) {
                    return Err(format!("occurs check failed for t{} in {:?}", v, other));
                }
                self.subst.insert(v, other);
                Ok(())
            }
            (Ty::Arrow(a1, r1), Ty::Arrow(a2, r2)) => {
                self.unify(&a1, &a2)?;
                self.unify(&r1, &r2)
            }
            (Ty::Tuple(ts1), Ty::Tuple(ts2)) if ts1.len() == ts2.len() => {
                for (x, y) in ts1.iter().zip(ts2.iter()) {
                    self.unify(x, y)?;
                }
                Ok(())
            }
            (Ty::Adt(n1, args1), Ty::Adt(n2, args2))
                if n1 == n2 && args1.len() == args2.len() =>
            {
                for (x, y) in args1.iter().zip(args2.iter()) {
                    self.unify(x, y)?;
                }
                Ok(())
            }
            (x, y) => Err(format!("type mismatch: {:?} vs {:?}", x, y)),
        }
    }

    fn convert_type_expr(&self, te: &TypeExpr, params: &BTreeMap<String, Ty>) -> Result<Ty, String> {
        match te {
            TypeExpr::Int => Ok(Ty::Int),
            TypeExpr::Bool => Ok(Ty::Bool),
            TypeExpr::Var(v) => params
                .get(v)
                .cloned()
                .ok_or_else(|| format!("unbound type variable '{}'", v)),
            TypeExpr::Arrow(a, b) => Ok(Ty::Arrow(
                Box::new(self.convert_type_expr(a, params)?),
                Box::new(self.convert_type_expr(b, params)?),
            )),
            TypeExpr::Tuple(ts) => {
                let mut out = Vec::with_capacity(ts.len());
                for t in ts {
                    out.push(self.convert_type_expr(t, params)?);
                }
                Ok(Ty::Tuple(out))
            }
            TypeExpr::Named(n, args) => {
                let mut out = Vec::with_capacity(args.len());
                for t in args {
                    out.push(self.convert_type_expr(t, params)?);
                }
                Ok(Ty::Adt(n.clone(), out))
            }
        }
    }

    fn instantiate_ctor(&mut self, info: &CtorInfo) -> Result<(Vec<Ty>, Ty), String> {
        let mut param_map = BTreeMap::new();
        let mut param_tys = Vec::with_capacity(info.type_params.len());
        for p in &info.type_params {
            let tv = self.fresh_var();
            param_map.insert(p.clone(), tv.clone());
            param_tys.push(tv);
        }
        let mut fields = Vec::with_capacity(info.field_types.len());
        for ft in &info.field_types {
            fields.push(self.convert_type_expr(ft, &param_map)?);
        }
        let ret = Ty::Adt(info.adt_name.clone(), param_tys);
        Ok((fields, ret))
    }

    fn register_type_decls(&mut self, decls: &[TypeDecl]) {
        for d in decls {
            let total = d.ctors.len();
            let mut infos = Vec::with_capacity(total);
            for (idx, c) in d.ctors.iter().enumerate() {
                let info = CtorInfo {
                    adt_name: d.name.clone(),
                    ctor_name: c.name.clone(),
                    tag: idx as u32,
                    type_params: d.type_params.clone(),
                    field_types: c.fields.clone(),
                    total_ctors: total,
                };
                self.ctors.insert(c.name.clone(), info.clone());
                infos.push(info);
            }
            self.adts.push(AdtInfo {
                name: d.name.clone(),
                type_params: d.type_params.clone(),
                ctors: infos,
            });
        }
    }

    /// Desugar top-level bindings into nested Let / LetRec around main_expr, then run Algorithm W.
    pub fn infer_program(mut self, prog: &Program) -> Result<TypedProgram, String> {
        self.register_type_decls(&prog.type_decls);

        // Desugar top-level bindings into a single expression
        let mut root = prog.main_expr.clone();
        for b in prog.bindings.iter().rev() {
            if b.is_rec {
                if b.params.is_empty() {
                    return Err(format!("top-level let rec '{}' requires params", b.name));
                }
                let first = b.params[0].clone();
                let mut inner = b.body.clone();
                for p in b.params[1..].iter().rev() {
                    inner = Expr::Fun(p.clone(), Box::new(inner));
                }
                root = Expr::LetRec {
                    name: b.name.clone(),
                    param: first,
                    rhs: Box::new(inner),
                    body: Box::new(root),
                };
            } else {
                let mut rhs = b.body.clone();
                for p in b.params.iter().rev() {
                    rhs = Expr::Fun(p.clone(), Box::new(rhs));
                }
                root = Expr::Let {
                    name: b.name.clone(),
                    rhs: Box::new(rhs),
                    body: Box::new(root),
                };
            }
        }

        let env = BTreeMap::new();
        let typed_raw = self.infer_expr(&root, &env)?;
        let typed = self.resolve_expr(typed_raw);
        let main_ty = typed.ty.clone();
        let schemes = self
            .inferred_schemes
            .iter()
            .map(|(n, t)| (n.clone(), self.apply(t)))
            .collect();

        Ok(TypedProgram {
            adts: self.adts,
            ctors: self.ctors,
            expr: typed,
            main_ty,
            inferred_schemes: schemes,
            unifications: self.unifications,
        })
    }

    fn infer_pat(
        &mut self,
        pat: &Pat,
        expected: &Ty,
        bindings: &mut BTreeMap<String, Ty>,
    ) -> Result<(), String> {
        match pat {
            Pat::Wild => Ok(()),
            Pat::Var(name) => {
                bindings.insert(name.clone(), self.apply(expected));
                Ok(())
            }
            Pat::Int(_) => self.unify(expected, &Ty::Int),
            Pat::Bool(_) => self.unify(expected, &Ty::Bool),
            Pat::Tuple(ps) => {
                let mut elem_tys = Vec::with_capacity(ps.len());
                for _ in ps {
                    elem_tys.push(self.fresh_var());
                }
                self.unify(expected, &Ty::Tuple(elem_tys.clone()))?;
                for (p, et) in ps.iter().zip(elem_tys.iter()) {
                    self.infer_pat(p, et, bindings)?;
                }
                Ok(())
            }
            Pat::Ctor(cname, subpats) => {
                let info = self
                    .ctors
                    .get(cname)
                    .cloned()
                    .ok_or_else(|| format!("unknown constructor in pattern: {}", cname))?;
                if info.field_types.len() != subpats.len() {
                    return Err(format!(
                        "constructor {} expects {} fields, got {}",
                        cname,
                        info.field_types.len(),
                        subpats.len()
                    ));
                }
                let (field_tys, ret_ty) = self.instantiate_ctor(&info)?;
                self.unify(expected, &ret_ty)?;
                for (sp, ft) in subpats.iter().zip(field_tys.iter()) {
                    self.infer_pat(sp, ft, bindings)?;
                }
                Ok(())
            }
            Pat::Or(a, b) => {
                let mut b1 = BTreeMap::new();
                let mut b2 = BTreeMap::new();
                self.infer_pat(a, expected, &mut b1)?;
                self.infer_pat(b, expected, &mut b2)?;
                for (k, t1) in b1 {
                    if let Some(t2) = b2.get(&k) {
                        self.unify(&t1, t2)?;
                    }
                    bindings.insert(k, self.apply(&t1));
                }
                Ok(())
            }
        }
    }

    fn infer_expr(
        &mut self,
        expr: &Expr,
        env: &BTreeMap<String, Scheme>,
    ) -> Result<TypedExpr, String> {
        match expr {
            Expr::Int(v) => Ok(TypedExpr {
                ty: Ty::Int,
                kind: TypedExprKind::Int(*v),
            }),
            Expr::Bool(b) => Ok(TypedExpr {
                ty: Ty::Bool,
                kind: TypedExprKind::Bool(*b),
            }),
            Expr::Var(name) => {
                let sch = env
                    .get(name)
                    .ok_or_else(|| format!("unbound variable '{}'", name))?;
                let ty = self.instantiate(sch);
                Ok(TypedExpr {
                    ty,
                    kind: TypedExprKind::Var(name.clone()),
                })
            }
            Expr::Fun(param, body) => {
                let arg_ty = self.fresh_var();
                let mut env2 = env.clone();
                env2.insert(
                    param.clone(),
                    Scheme {
                        vars: Vec::new(),
                        ty: arg_ty.clone(),
                    },
                );
                let tbody = self.infer_expr(body, &env2)?;
                let fn_ty = Ty::Arrow(Box::new(self.apply(&arg_ty)), Box::new(tbody.ty.clone()));
                Ok(TypedExpr {
                    ty: fn_ty,
                    kind: TypedExprKind::Fun(param.clone(), Box::new(tbody)),
                })
            }
            Expr::App(f, arg) => {
                let tf = self.infer_expr(f, env)?;
                let targ = self.infer_expr(arg, env)?;
                let ret = self.fresh_var();
                self.unify(
                    &tf.ty,
                    &Ty::Arrow(Box::new(targ.ty.clone()), Box::new(ret.clone())),
                )?;
                Ok(TypedExpr {
                    ty: self.apply(&ret),
                    kind: TypedExprKind::App(Box::new(tf), Box::new(targ)),
                })
            }
            Expr::Let { name, rhs, body } => {
                let trhs = self.infer_expr(rhs, env)?;
                let sch = self.generalize(env, &trhs.ty);
                self.inferred_schemes.push((name.clone(), sch.ty.clone()));
                let mut env2 = env.clone();
                env2.insert(name.clone(), sch);
                let tbody = self.infer_expr(body, &env2)?;
                Ok(TypedExpr {
                    ty: tbody.ty.clone(),
                    kind: TypedExprKind::Let {
                        name: name.clone(),
                        rhs: Box::new(trhs),
                        body: Box::new(tbody),
                    },
                })
            }
            Expr::LetRec {
                name,
                param,
                rhs,
                body,
            } => {
                let arg_ty = self.fresh_var();
                let ret_ty = self.fresh_var();
                let fn_ty = Ty::Arrow(Box::new(arg_ty.clone()), Box::new(ret_ty.clone()));
                let mut env_rec = env.clone();
                env_rec.insert(
                    name.clone(),
                    Scheme {
                        vars: Vec::new(),
                        ty: fn_ty.clone(),
                    },
                );
                env_rec.insert(
                    param.clone(),
                    Scheme {
                        vars: Vec::new(),
                        ty: arg_ty.clone(),
                    },
                );
                let trhs = self.infer_expr(rhs, &env_rec)?;
                self.unify(&trhs.ty, &ret_ty)?;
                let resolved_fn = self.apply(&fn_ty);
                let sch = self.generalize(env, &resolved_fn);
                self.inferred_schemes.push((name.clone(), sch.ty.clone()));

                let mut env_body = env.clone();
                env_body.insert(name.clone(), sch);
                let tbody = self.infer_expr(body, &env_body)?;
                Ok(TypedExpr {
                    ty: tbody.ty.clone(),
                    kind: TypedExprKind::LetRec {
                        name: name.clone(),
                        param: param.clone(),
                        rhs: Box::new(trhs),
                        body: Box::new(tbody),
                    },
                })
            }
            Expr::If {
                cond,
                then_br,
                else_br,
            } => {
                let tc = self.infer_expr(cond, env)?;
                self.unify(&tc.ty, &Ty::Bool)?;
                let tt = self.infer_expr(then_br, env)?;
                let te = self.infer_expr(else_br, env)?;
                self.unify(&tt.ty, &te.ty)?;
                Ok(TypedExpr {
                    ty: self.apply(&tt.ty),
                    kind: TypedExprKind::If {
                        cond: Box::new(tc),
                        then_br: Box::new(tt),
                        else_br: Box::new(te),
                    },
                })
            }
            Expr::BinOp { op, lhs, rhs } => {
                let tl = self.infer_expr(lhs, env)?;
                let tr = self.infer_expr(rhs, env)?;
                let res_ty = match op {
                    BinOp::Add | BinOp::Sub | BinOp::Mul | BinOp::Div | BinOp::Mod => {
                        self.unify(&tl.ty, &Ty::Int)?;
                        self.unify(&tr.ty, &Ty::Int)?;
                        Ty::Int
                    }
                    BinOp::Lt | BinOp::Le | BinOp::Gt | BinOp::Ge => {
                        self.unify(&tl.ty, &Ty::Int)?;
                        self.unify(&tr.ty, &Ty::Int)?;
                        Ty::Bool
                    }
                    BinOp::Eq | BinOp::Ne => {
                        self.unify(&tl.ty, &tr.ty)?;
                        Ty::Bool
                    }
                    BinOp::And | BinOp::Or => {
                        self.unify(&tl.ty, &Ty::Bool)?;
                        self.unify(&tr.ty, &Ty::Bool)?;
                        Ty::Bool
                    }
                };
                Ok(TypedExpr {
                    ty: res_ty,
                    kind: TypedExprKind::BinOp {
                        op: *op,
                        lhs: Box::new(tl),
                        rhs: Box::new(tr),
                    },
                })
            }
            Expr::UnOp { op, arg } => {
                let ta = self.infer_expr(arg, env)?;
                let res_ty = match op {
                    UnOp::Neg => {
                        self.unify(&ta.ty, &Ty::Int)?;
                        Ty::Int
                    }
                    UnOp::Not => {
                        self.unify(&ta.ty, &Ty::Bool)?;
                        Ty::Bool
                    }
                };
                Ok(TypedExpr {
                    ty: res_ty,
                    kind: TypedExprKind::UnOp {
                        op: *op,
                        arg: Box::new(ta),
                    },
                })
            }
            Expr::Tuple(es) => {
                let mut tes = Vec::with_capacity(es.len());
                let mut tys = Vec::with_capacity(es.len());
                for e in es {
                    let te = self.infer_expr(e, env)?;
                    tys.push(te.ty.clone());
                    tes.push(te);
                }
                Ok(TypedExpr {
                    ty: Ty::Tuple(tys),
                    kind: TypedExprKind::Tuple(tes),
                })
            }
            Expr::Ctor(cname, args) => {
                let info = self
                    .ctors
                    .get(cname)
                    .cloned()
                    .ok_or_else(|| format!("unknown constructor '{}'", cname))?;
                if info.field_types.len() != args.len() {
                    return Err(format!(
                        "constructor {} expects {} args, got {}",
                        cname,
                        info.field_types.len(),
                        args.len()
                    ));
                }
                let (field_tys, ret_ty) = self.instantiate_ctor(&info)?;
                let mut targs = Vec::with_capacity(args.len());
                for (a, ft) in args.iter().zip(field_tys.iter()) {
                    let ta = self.infer_expr(a, env)?;
                    self.unify(&ta.ty, ft)?;
                    targs.push(ta);
                }
                Ok(TypedExpr {
                    ty: self.apply(&ret_ty),
                    kind: TypedExprKind::Ctor {
                        adt: info.adt_name,
                        ctor: info.ctor_name,
                        tag: info.tag,
                        args: targs,
                    },
                })
            }
            Expr::Match { scrutinee, arms } => {
                let tscrut = self.infer_expr(scrutinee, env)?;
                let result_ty = self.fresh_var();
                let mut tarms = Vec::with_capacity(arms.len());
                for arm in arms {
                    let mut pbinds = BTreeMap::new();
                    self.infer_pat(&arm.pat, &tscrut.ty, &mut pbinds)?;
                    let mut env2 = env.clone();
                    for (k, v) in pbinds {
                        env2.insert(
                            k,
                            Scheme {
                                vars: Vec::new(),
                                ty: v,
                            },
                        );
                    }
                    let tbody = self.infer_expr(&arm.body, &env2)?;
                    self.unify(&result_ty, &tbody.ty)?;
                    tarms.push(TypedArm {
                        pat: arm.pat.clone(),
                        body: tbody,
                    });
                }
                Ok(TypedExpr {
                    ty: self.apply(&result_ty),
                    kind: TypedExprKind::Match {
                        scrutinee: Box::new(tscrut),
                        arms: tarms,
                    },
                })
            }
        }
    }

    fn resolve_expr(&self, e: TypedExpr) -> TypedExpr {
        let ty = self.apply(&e.ty);
        let kind = match e.kind {
            TypedExprKind::Int(v) => TypedExprKind::Int(v),
            TypedExprKind::Bool(b) => TypedExprKind::Bool(b),
            TypedExprKind::Var(s) => TypedExprKind::Var(s),
            TypedExprKind::Fun(p, b) => TypedExprKind::Fun(p, Box::new(self.resolve_expr(*b))),
            TypedExprKind::App(f, a) => {
                TypedExprKind::App(Box::new(self.resolve_expr(*f)), Box::new(self.resolve_expr(*a)))
            }
            TypedExprKind::Let { name, rhs, body } => TypedExprKind::Let {
                name,
                rhs: Box::new(self.resolve_expr(*rhs)),
                body: Box::new(self.resolve_expr(*body)),
            },
            TypedExprKind::LetRec {
                name,
                param,
                rhs,
                body,
            } => TypedExprKind::LetRec {
                name,
                param,
                rhs: Box::new(self.resolve_expr(*rhs)),
                body: Box::new(self.resolve_expr(*body)),
            },
            TypedExprKind::If {
                cond,
                then_br,
                else_br,
            } => TypedExprKind::If {
                cond: Box::new(self.resolve_expr(*cond)),
                then_br: Box::new(self.resolve_expr(*then_br)),
                else_br: Box::new(self.resolve_expr(*else_br)),
            },
            TypedExprKind::BinOp { op, lhs, rhs } => TypedExprKind::BinOp {
                op,
                lhs: Box::new(self.resolve_expr(*lhs)),
                rhs: Box::new(self.resolve_expr(*rhs)),
            },
            TypedExprKind::UnOp { op, arg } => TypedExprKind::UnOp {
                op,
                arg: Box::new(self.resolve_expr(*arg)),
            },
            TypedExprKind::Tuple(es) => {
                TypedExprKind::Tuple(es.into_iter().map(|x| self.resolve_expr(x)).collect())
            }
            TypedExprKind::Ctor {
                adt,
                ctor,
                tag,
                args,
            } => TypedExprKind::Ctor {
                adt,
                ctor,
                tag,
                args: args.into_iter().map(|x| self.resolve_expr(x)).collect(),
            },
            TypedExprKind::Match { scrutinee, arms } => TypedExprKind::Match {
                scrutinee: Box::new(self.resolve_expr(*scrutinee)),
                arms: arms
                    .into_iter()
                    .map(|a| TypedArm {
                        pat: a.pat,
                        body: self.resolve_expr(a.body),
                    })
                    .collect(),
            },
        };
        TypedExpr { ty, kind }
    }
}
