extern crate alloc;

use alloc::boxed::Box;
use alloc::collections::{BTreeMap, BTreeSet};
use alloc::string::String;
use alloc::vec::Vec;

use crate::ast::{BinOp, Pat, UnOp};
use crate::decision_tree::{compile_match, DecisionTree};
use crate::types::{AdtInfo, CtorInfo, TypedExpr, TypedExprKind, TypedProgram};

/// Flat Closure-Converted IR (CCIR) ready for WasmGC code generation.
#[derive(Debug, Clone)]
pub struct CcModule {
    pub adts: Vec<AdtInfo>,
    pub ctors: BTreeMap<String, CtorInfo>,
    pub tuple_arities: BTreeSet<usize>,
    pub closures: Vec<CcClosureFn>,
    pub main_body: CcExpr,
    pub total_dt_nodes: usize,
}

#[derive(Debug, Clone)]
pub struct CcClosureFn {
    pub id: u32,
    pub self_name: Option<String>,
    pub param: String,
    pub captures: Vec<String>,
    pub body: CcExpr,
}

#[derive(Debug, Clone)]
pub enum CcExpr {
    Int(i32),
    Bool(bool),
    Local(String),
    SelfClos,
    EnvGet {
        clos_id: u32,
        slot: u32,
    },
    MakeClosure {
        clos_id: u32,
        captures: Vec<CcExpr>,
    },
    App(Box<CcExpr>, Box<CcExpr>),
    Let {
        name: String,
        rhs: Box<CcExpr>,
        body: Box<CcExpr>,
    },
    If {
        cond: Box<CcExpr>,
        then_br: Box<CcExpr>,
        else_br: Box<CcExpr>,
    },
    BinOp {
        op: BinOp,
        lhs: Box<CcExpr>,
        rhs: Box<CcExpr>,
    },
    UnOp {
        op: UnOp,
        arg: Box<CcExpr>,
    },
    Tuple(Vec<CcExpr>),
    Ctor {
        adt: String,
        ctor: String,
        tag: u32,
        args: Vec<CcExpr>,
    },
    Match {
        scrutinee: Box<CcExpr>,
        tree: DecisionTree,
        arm_bodies: Vec<CcExpr>,
    },
}

struct ClosureConverter<'a> {
    ctors: &'a BTreeMap<String, CtorInfo>,
    tuple_arities: BTreeSet<usize>,
    closures: Vec<CcClosureFn>,
    total_dt_nodes: usize,
}

pub fn closure_convert(prog: &TypedProgram) -> CcModule {
    let mut conv = ClosureConverter {
        ctors: &prog.ctors,
        tuple_arities: BTreeSet::new(),
        closures: Vec::new(),
        total_dt_nodes: 0,
    };
    let scope = Scope::root();
    let main_body = conv.lower(&prog.expr, &scope);
    CcModule {
        adts: prog.adts.clone(),
        ctors: prog.ctors.clone(),
        tuple_arities: conv.tuple_arities,
        closures: conv.closures,
        main_body,
        total_dt_nodes: conv.total_dt_nodes,
    }
}

#[derive(Clone)]
struct Scope {
    locals: BTreeSet<String>,
    self_name: Option<String>,
    clos_id: Option<u32>,
    env_slots: BTreeMap<String, u32>,
}

impl Scope {
    fn root() -> Self {
        Self {
            locals: BTreeSet::new(),
            self_name: None,
            clos_id: None,
            env_slots: BTreeMap::new(),
        }
    }

    fn with_local(&self, name: &str) -> Self {
        let mut s = self.clone();
        s.locals.insert(String::from(name));
        s
    }

    fn lookup(&self, name: &str) -> CcExpr {
        if self.locals.contains(name) {
            CcExpr::Local(String::from(name))
        } else if self.self_name.as_deref() == Some(name) {
            CcExpr::SelfClos
        } else if let (Some(cid), Some(&slot)) = (self.clos_id, self.env_slots.get(name)) {
            CcExpr::EnvGet { clos_id: cid, slot }
        } else {
            CcExpr::Local(String::from(name))
        }
    }
}

impl<'a> ClosureConverter<'a> {
    fn lower(&mut self, expr: &TypedExpr, scope: &Scope) -> CcExpr {
        match &expr.kind {
            TypedExprKind::Int(v) => CcExpr::Int(*v),
            TypedExprKind::Bool(b) => CcExpr::Bool(*b),
            TypedExprKind::Var(name) => scope.lookup(name),
            TypedExprKind::Fun(param, body) => {
                let mut bound = BTreeSet::new();
                bound.insert(param.clone());
                let mut fvs = BTreeSet::new();
                collect_fvs(body, &bound, &mut fvs);
                let captures: Vec<String> = fvs.into_iter().collect();

                let cid = self.closures.len() as u32;
                let mut env_slots = BTreeMap::new();
                for (idx, cap) in captures.iter().enumerate() {
                    env_slots.insert(cap.clone(), idx as u32);
                }
                let mut inner_locals = BTreeSet::new();
                inner_locals.insert(param.clone());
                let inner_scope = Scope {
                    locals: inner_locals,
                    self_name: None,
                    clos_id: Some(cid),
                    env_slots,
                };

                // Reserve slot so nested closures get monotonic IDs
                self.closures.push(CcClosureFn {
                    id: cid,
                    self_name: None,
                    param: param.clone(),
                    captures: captures.clone(),
                    body: CcExpr::Int(0),
                });
                let lowered_body = self.lower(body, &inner_scope);
                self.closures[cid as usize].body = lowered_body;

                let cap_exprs = captures.iter().map(|c| scope.lookup(c)).collect();
                CcExpr::MakeClosure {
                    clos_id: cid,
                    captures: cap_exprs,
                }
            }
            TypedExprKind::LetRec {
                name,
                param,
                rhs,
                body,
            } => {
                let mut bound = BTreeSet::new();
                bound.insert(name.clone());
                bound.insert(param.clone());
                let mut fvs = BTreeSet::new();
                collect_fvs(rhs, &bound, &mut fvs);
                let captures: Vec<String> = fvs.into_iter().collect();

                let cid = self.closures.len() as u32;
                let mut env_slots = BTreeMap::new();
                for (idx, cap) in captures.iter().enumerate() {
                    env_slots.insert(cap.clone(), idx as u32);
                }
                let mut inner_locals = BTreeSet::new();
                inner_locals.insert(param.clone());
                let inner_scope = Scope {
                    locals: inner_locals,
                    self_name: Some(name.clone()),
                    clos_id: Some(cid),
                    env_slots,
                };

                self.closures.push(CcClosureFn {
                    id: cid,
                    self_name: Some(name.clone()),
                    param: param.clone(),
                    captures: captures.clone(),
                    body: CcExpr::Int(0),
                });
                let lowered_rhs = self.lower(rhs, &inner_scope);
                self.closures[cid as usize].body = lowered_rhs;

                let cap_exprs = captures.iter().map(|c| scope.lookup(c)).collect();
                let make_clos = CcExpr::MakeClosure {
                    clos_id: cid,
                    captures: cap_exprs,
                };
                let body_scope = scope.with_local(name);
                let lowered_body = self.lower(body, &body_scope);
                CcExpr::Let {
                    name: name.clone(),
                    rhs: Box::new(make_clos),
                    body: Box::new(lowered_body),
                }
            }
            TypedExprKind::App(f, a) => {
                CcExpr::App(Box::new(self.lower(f, scope)), Box::new(self.lower(a, scope)))
            }
            TypedExprKind::Let { name, rhs, body } => {
                let lrhs = self.lower(rhs, scope);
                let body_scope = scope.with_local(name);
                let lbody = self.lower(body, &body_scope);
                CcExpr::Let {
                    name: name.clone(),
                    rhs: Box::new(lrhs),
                    body: Box::new(lbody),
                }
            }
            TypedExprKind::If {
                cond,
                then_br,
                else_br,
            } => CcExpr::If {
                cond: Box::new(self.lower(cond, scope)),
                then_br: Box::new(self.lower(then_br, scope)),
                else_br: Box::new(self.lower(else_br, scope)),
            },
            TypedExprKind::BinOp { op, lhs, rhs } => CcExpr::BinOp {
                op: *op,
                lhs: Box::new(self.lower(lhs, scope)),
                rhs: Box::new(self.lower(rhs, scope)),
            },
            TypedExprKind::UnOp { op, arg } => CcExpr::UnOp {
                op: *op,
                arg: Box::new(self.lower(arg, scope)),
            },
            TypedExprKind::Tuple(es) => {
                self.tuple_arities.insert(es.len());
                CcExpr::Tuple(es.iter().map(|e| self.lower(e, scope)).collect())
            }
            TypedExprKind::Ctor {
                adt,
                ctor,
                tag,
                args,
            } => CcExpr::Ctor {
                adt: adt.clone(),
                ctor: ctor.clone(),
                tag: *tag,
                args: args.iter().map(|e| self.lower(e, scope)).collect(),
            },
            TypedExprKind::Match { scrutinee, arms } => {
                let lscrut = self.lower(scrutinee, scope);
                let pats: Vec<Pat> = arms.iter().map(|a| a.pat.clone()).collect();
                for p in &pats {
                    record_pat_tuples(p, &mut self.tuple_arities);
                }
                let (tree, stats) = compile_match(&pats, self.ctors);
                self.total_dt_nodes += stats.tree_nodes;

                let mut arm_bodies = Vec::with_capacity(arms.len());
                for arm in arms {
                    let mut pvars = BTreeSet::new();
                    collect_pat_vars(&arm.pat, &mut pvars);
                    let mut arm_scope = scope.clone();
                    for v in pvars {
                        arm_scope.locals.insert(v);
                    }
                    arm_bodies.push(self.lower(&arm.body, &arm_scope));
                }
                CcExpr::Match {
                    scrutinee: Box::new(lscrut),
                    tree,
                    arm_bodies,
                }
            }
        }
    }
}

fn record_pat_tuples(p: &Pat, arities: &mut BTreeSet<usize>) {
    match p {
        Pat::Tuple(ps) => {
            arities.insert(ps.len());
            for s in ps {
                record_pat_tuples(s, arities);
            }
        }
        Pat::Ctor(_, ps) => {
            for s in ps {
                record_pat_tuples(s, arities);
            }
        }
        Pat::Or(a, b) => {
            record_pat_tuples(a, arities);
            record_pat_tuples(b, arities);
        }
        _ => {}
    }
}

fn collect_pat_vars(p: &Pat, out: &mut BTreeSet<String>) {
    match p {
        Pat::Var(v) => {
            out.insert(v.clone());
        }
        Pat::Tuple(ps) | Pat::Ctor(_, ps) => {
            for s in ps {
                collect_pat_vars(s, out);
            }
        }
        Pat::Or(a, b) => {
            collect_pat_vars(a, out);
            collect_pat_vars(b, out);
        }
        _ => {}
    }
}

fn collect_fvs(e: &TypedExpr, bound: &BTreeSet<String>, out: &mut BTreeSet<String>) {
    match &e.kind {
        TypedExprKind::Int(_) | TypedExprKind::Bool(_) => {}
        TypedExprKind::Var(v) => {
            if !bound.contains(v) {
                out.insert(v.clone());
            }
        }
        TypedExprKind::Fun(p, body) => {
            let mut b2 = bound.clone();
            b2.insert(p.clone());
            collect_fvs(body, &b2, out);
        }
        TypedExprKind::App(f, a) => {
            collect_fvs(f, bound, out);
            collect_fvs(a, bound, out);
        }
        TypedExprKind::Let { name, rhs, body } => {
            collect_fvs(rhs, bound, out);
            let mut b2 = bound.clone();
            b2.insert(name.clone());
            collect_fvs(body, &b2, out);
        }
        TypedExprKind::LetRec {
            name,
            param,
            rhs,
            body,
        } => {
            let mut b_rhs = bound.clone();
            b_rhs.insert(name.clone());
            b_rhs.insert(param.clone());
            collect_fvs(rhs, &b_rhs, out);
            let mut b_body = bound.clone();
            b_body.insert(name.clone());
            collect_fvs(body, &b_body, out);
        }
        TypedExprKind::If {
            cond,
            then_br,
            else_br,
        } => {
            collect_fvs(cond, bound, out);
            collect_fvs(then_br, bound, out);
            collect_fvs(else_br, bound, out);
        }
        TypedExprKind::BinOp { lhs, rhs, .. } => {
            collect_fvs(lhs, bound, out);
            collect_fvs(rhs, bound, out);
        }
        TypedExprKind::UnOp { arg, .. } => collect_fvs(arg, bound, out),
        TypedExprKind::Tuple(es) | TypedExprKind::Ctor { args: es, .. } => {
            for x in es {
                collect_fvs(x, bound, out);
            }
        }
        TypedExprKind::Match { scrutinee, arms } => {
            collect_fvs(scrutinee, bound, out);
            for arm in arms {
                let mut b2 = bound.clone();
                collect_pat_vars(&arm.pat, &mut b2);
                collect_fvs(&arm.body, &b2, out);
            }
        }
    }
}
