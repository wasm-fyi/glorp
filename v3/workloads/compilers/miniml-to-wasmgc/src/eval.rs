extern crate alloc;

use alloc::collections::BTreeMap;
use alloc::format;
use alloc::rc::Rc;
use alloc::string::String;
use alloc::vec::Vec;

use crate::ast::{BinOp, UnOp};
use crate::closure::{CcExpr, CcModule};
use crate::decision_tree::{DecisionTree, Occurrence, Step};

/// Reference WasmGC-semantics evaluator over Closure-Converted IR + Maranget Decision Trees.
/// Executes the exact same runtime model (i31 ints/bools, tagged ADT structs, tuples, flat closures)
/// to verify semantic correctness of every compiled Mini-ML program.
#[derive(Clone, Debug)]
pub enum GcVal {
    I31(i32),
    Ctor {
        tag: u32,
        name: String,
        fields: Rc<Vec<GcVal>>,
    },
    Tuple(Rc<Vec<GcVal>>),
    Closure {
        clos_id: u32,
        env: Rc<Vec<GcVal>>,
    },
}

impl GcVal {
    pub fn as_i31(&self) -> Result<i32, String> {
        match self {
            GcVal::I31(v) => Ok(*v),
            other => Err(format!("expected i31, got {:?}", other)),
        }
    }
}

pub struct EvalStats {
    pub result: i32,
    pub closure_calls: u64,
    pub struct_allocs: u64,
    pub dt_dispatches: u64,
}

struct Evaluator<'a> {
    cc: &'a CcModule,
    closure_calls: u64,
    struct_allocs: u64,
    dt_dispatches: u64,
}

pub fn eval_cc_module(cc: &CcModule) -> Result<EvalStats, String> {
    let mut ev = Evaluator {
        cc,
        closure_calls: 0,
        struct_allocs: 0,
        dt_dispatches: 0,
    };
    let locals = BTreeMap::new();
    let val = ev.eval(&cc.main_body, &locals, None)?;
    Ok(EvalStats {
        result: val.as_i31()?,
        closure_calls: ev.closure_calls,
        struct_allocs: ev.struct_allocs,
        dt_dispatches: ev.dt_dispatches,
    })
}

impl<'a> Evaluator<'a> {
    fn eval(
        &mut self,
        expr: &CcExpr,
        locals: &BTreeMap<String, GcVal>,
        cur_clos: Option<&GcVal>,
    ) -> Result<GcVal, String> {
        match expr {
            CcExpr::Int(v) => Ok(GcVal::I31(*v)),
            CcExpr::Bool(b) => Ok(GcVal::I31(if *b { 1 } else { 0 })),
            CcExpr::Local(name) => locals
                .get(name)
                .cloned()
                .ok_or_else(|| format!("unbound local {}", name)),
            CcExpr::SelfClos => cur_clos
                .cloned()
                .ok_or_else(|| String::from("SelfClos outside closure")),
            CcExpr::EnvGet { slot, .. } => match cur_clos {
                Some(GcVal::Closure { env, .. }) => Ok(env[*slot as usize].clone()),
                _ => Err(String::from("EnvGet without active closure")),
            },
            CcExpr::MakeClosure { clos_id, captures } => {
                let mut env = Vec::with_capacity(captures.len());
                for c in captures {
                    env.push(self.eval(c, locals, cur_clos)?);
                }
                self.struct_allocs += 1;
                Ok(GcVal::Closure {
                    clos_id: *clos_id,
                    env: Rc::new(env),
                })
            }
            CcExpr::App(f, arg) => {
                let fv = self.eval(f, locals, cur_clos)?;
                let av = self.eval(arg, locals, cur_clos)?;
                match &fv {
                    GcVal::Closure { clos_id, .. } => {
                        self.closure_calls += 1;
                        let cl = &self.cc.closures[*clos_id as usize];
                        let mut next_locals = BTreeMap::new();
                        next_locals.insert(cl.param.clone(), av);
                        self.eval(&cl.body, &next_locals, Some(&fv))
                    }
                    other => Err(format!("attempt to call non-closure: {:?}", other)),
                }
            }
            CcExpr::Let { name, rhs, body } => {
                let rv = self.eval(rhs, locals, cur_clos)?;
                let mut l2 = locals.clone();
                l2.insert(name.clone(), rv);
                self.eval(body, &l2, cur_clos)
            }
            CcExpr::If {
                cond,
                then_br,
                else_br,
            } => {
                let cv = self.eval(cond, locals, cur_clos)?.as_i31()?;
                if cv != 0 {
                    self.eval(then_br, locals, cur_clos)
                } else {
                    self.eval(else_br, locals, cur_clos)
                }
            }
            CcExpr::BinOp { op, lhs, rhs } => match op {
                BinOp::And => {
                    let lv = self.eval(lhs, locals, cur_clos)?.as_i31()?;
                    if lv == 0 {
                        Ok(GcVal::I31(0))
                    } else {
                        self.eval(rhs, locals, cur_clos)
                    }
                }
                BinOp::Or => {
                    let lv = self.eval(lhs, locals, cur_clos)?.as_i31()?;
                    if lv != 0 {
                        Ok(GcVal::I31(1))
                    } else {
                        self.eval(rhs, locals, cur_clos)
                    }
                }
                _ => {
                    let l = self.eval(lhs, locals, cur_clos)?.as_i31()?;
                    let r = self.eval(rhs, locals, cur_clos)?.as_i31()?;
                    let out = match op {
                        BinOp::Add => l.wrapping_add(r),
                        BinOp::Sub => l.wrapping_sub(r),
                        BinOp::Mul => l.wrapping_mul(r),
                        BinOp::Div => l.wrapping_div(r),
                        BinOp::Mod => l.wrapping_rem(r),
                        BinOp::Eq => i32::from(l == r),
                        BinOp::Ne => i32::from(l != r),
                        BinOp::Lt => i32::from(l < r),
                        BinOp::Le => i32::from(l <= r),
                        BinOp::Gt => i32::from(l > r),
                        BinOp::Ge => i32::from(l >= r),
                        BinOp::And | BinOp::Or => unreachable!(),
                    };
                    Ok(GcVal::I31(out))
                }
            },
            CcExpr::UnOp { op, arg } => {
                let a = self.eval(arg, locals, cur_clos)?.as_i31()?;
                let out = match op {
                    UnOp::Neg => a.wrapping_neg(),
                    UnOp::Not => i32::from(a == 0),
                };
                Ok(GcVal::I31(out))
            }
            CcExpr::Tuple(items) => {
                let mut vals = Vec::with_capacity(items.len());
                for it in items {
                    vals.push(self.eval(it, locals, cur_clos)?);
                }
                self.struct_allocs += 1;
                Ok(GcVal::Tuple(Rc::new(vals)))
            }
            CcExpr::Ctor { ctor, tag, args, .. } => {
                let mut vals = Vec::with_capacity(args.len());
                for a in args {
                    vals.push(self.eval(a, locals, cur_clos)?);
                }
                self.struct_allocs += 1;
                Ok(GcVal::Ctor {
                    tag: *tag,
                    name: ctor.clone(),
                    fields: Rc::new(vals),
                })
            }
            CcExpr::Match {
                scrutinee,
                tree,
                arm_bodies,
            } => {
                let sv = self.eval(scrutinee, locals, cur_clos)?;
                self.eval_dt(&sv, tree, arm_bodies, locals, cur_clos)
            }
        }
    }

    fn project(&self, root: &GcVal, occ: &Occurrence) -> Result<GcVal, String> {
        let mut cur = root.clone();
        for step in &occ.0 {
            match (step, cur) {
                (Step::CtorField { field_idx, .. }, GcVal::Ctor { fields, .. }) => {
                    cur = fields[*field_idx].clone();
                }
                (Step::TupleField { field_idx, .. }, GcVal::Tuple(items)) => {
                    cur = items[*field_idx].clone();
                }
                (s, v) => return Err(format!("bad projection {:?} on {:?}", s, v)),
            }
        }
        Ok(cur)
    }

    fn eval_dt(
        &mut self,
        scrut: &GcVal,
        dt: &DecisionTree,
        arm_bodies: &[CcExpr],
        locals: &BTreeMap<String, GcVal>,
        cur_clos: Option<&GcVal>,
    ) -> Result<GcVal, String> {
        self.dt_dispatches += 1;
        match dt {
            DecisionTree::Fail => Err(String::from("non-exhaustive match failure")),
            DecisionTree::Leaf { arm_idx, bindings } => {
                let mut l2 = locals.clone();
                for (name, occ) in bindings {
                    let v = self.project(scrut, occ)?;
                    l2.insert(name.clone(), v);
                }
                self.eval(&arm_bodies[*arm_idx], &l2, cur_clos)
            }
            DecisionTree::ExpandTuple { next, .. } => {
                self.eval_dt(scrut, next, arm_bodies, locals, cur_clos)
            }
            DecisionTree::SwitchBool {
                occ,
                on_true,
                on_false,
            } => {
                let v = self.project(scrut, occ)?.as_i31()?;
                if v != 0 {
                    self.eval_dt(scrut, on_true, arm_bodies, locals, cur_clos)
                } else {
                    self.eval_dt(scrut, on_false, arm_bodies, locals, cur_clos)
                }
            }
            DecisionTree::SwitchInt {
                occ,
                cases,
                default,
            } => {
                let v = self.project(scrut, occ)?.as_i31()?;
                for (lit, sub) in cases {
                    if *lit == v {
                        return self.eval_dt(scrut, sub, arm_bodies, locals, cur_clos);
                    }
                }
                self.eval_dt(scrut, default, arm_bodies, locals, cur_clos)
            }
            DecisionTree::SwitchCtor {
                occ,
                cases,
                default,
            } => {
                let v = self.project(scrut, occ)?;
                if let GcVal::Ctor { name, .. } = &v {
                    for (cname, _, _, sub) in cases {
                        if cname == name {
                            return self.eval_dt(scrut, sub, arm_bodies, locals, cur_clos);
                        }
                    }
                }
                if let Some(d) = default {
                    self.eval_dt(scrut, d, arm_bodies, locals, cur_clos)
                } else {
                    Err(format!("unmatched constructor {:?}", v))
                }
            }
        }
    }
}
