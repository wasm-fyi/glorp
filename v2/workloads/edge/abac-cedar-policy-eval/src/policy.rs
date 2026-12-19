use alloc::boxed::Box;
use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec::Vec;
use serde::{Deserialize, Serialize};

use crate::entities::{AttrValue, EntityStore, EntityUid};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Effect {
    Permit,
    Forbid,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub enum ScopeConstraint {
    Any,
    Eq(EntityUid),
    In(EntityUid),
    Is(String),
    IsIn(String, EntityUid),
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub enum ActionConstraint {
    Any,
    Eq(EntityUid),
    In(Vec<EntityUid>),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum VarRef {
    Principal,
    Action,
    Resource,
    Context,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub enum Expr {
    Literal(AttrValue),
    Var(VarRef),
    GetAttr(Box<Expr>, String),
    HasAttr(Box<Expr>, String),
    Eq(Box<Expr>, Box<Expr>),
    Lt(Box<Expr>, Box<Expr>),
    Le(Box<Expr>, Box<Expr>),
    In(Box<Expr>, Box<Expr>),
    Contains(Box<Expr>, Box<Expr>),
    IpInRange(Box<Expr>, Box<Expr>),
    And(Box<Expr>, Box<Expr>),
    Or(Box<Expr>, Box<Expr>),
    Not(Box<Expr>),
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Policy {
    pub id: String,
    pub effect: Effect,
    pub principal: ScopeConstraint,
    pub action: ActionConstraint,
    pub resource: ScopeConstraint,
    pub when: Option<Expr>,
    pub unless: Option<Expr>,
}

pub struct AuthRequest {
    pub principal: EntityUid,
    pub action: EntityUid,
    pub resource: EntityUid,
    pub context: BTreeMap<String, AttrValue>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Decision {
    Allow,
    Deny,
}

pub struct AuthResponse {
    pub decision: Decision,
    pub determining_permits: Vec<usize>,
    pub determining_forbids: Vec<usize>,
    pub eval_errors: u32,
}

fn match_scope(c: &ScopeConstraint, entity: &EntityUid, store: &EntityStore) -> bool {
    match c {
        ScopeConstraint::Any => true,
        ScopeConstraint::Eq(target) => entity == target,
        ScopeConstraint::In(ancestor) => store.is_in(entity, ancestor),
        ScopeConstraint::Is(ty) => &entity.ty == ty,
        ScopeConstraint::IsIn(ty, ancestor) => &entity.ty == ty && store.is_in(entity, ancestor),
    }
}

fn match_action(c: &ActionConstraint, action: &EntityUid, store: &EntityStore) -> bool {
    match c {
        ActionConstraint::Any => true,
        ActionConstraint::Eq(target) => action == target,
        ActionConstraint::In(ancestors) => ancestors.iter().any(|a| store.is_in(action, a)),
    }
}

enum EvalVal<'a> {
    Owned(AttrValue),
    ContextMap(&'a BTreeMap<String, AttrValue>),
}

impl<'a> EvalVal<'a> {
    fn into_attr(self) -> Result<AttrValue, ()> {
        match self {
            EvalVal::Owned(v) => Ok(v),
            EvalVal::ContextMap(_) => Err(()),
        }
    }
}

fn eval_expr<'a>(
    expr: &Expr,
    req: &'a AuthRequest,
    store: &EntityStore,
) -> Result<EvalVal<'a>, ()> {
    match expr {
        Expr::Literal(v) => Ok(EvalVal::Owned(v.clone())),
        Expr::Var(vref) => match vref {
            VarRef::Principal => Ok(EvalVal::Owned(AttrValue::Entity(req.principal.clone()))),
            VarRef::Action => Ok(EvalVal::Owned(AttrValue::Entity(req.action.clone()))),
            VarRef::Resource => Ok(EvalVal::Owned(AttrValue::Entity(req.resource.clone()))),
            VarRef::Context => Ok(EvalVal::ContextMap(&req.context)),
        },
        Expr::GetAttr(base, field) => match eval_expr(base, req, store)? {
            EvalVal::ContextMap(map) => map.get(field).cloned().map(EvalVal::Owned).ok_or(()),
            EvalVal::Owned(AttrValue::Entity(uid)) => store
                .get_attr(&uid, field)
                .cloned()
                .map(EvalVal::Owned)
                .ok_or(()),
            _ => Err(()),
        },
        Expr::HasAttr(base, field) => match eval_expr(base, req, store)? {
            EvalVal::ContextMap(map) => Ok(EvalVal::Owned(AttrValue::Bool(map.contains_key(field)))),
            EvalVal::Owned(AttrValue::Entity(uid)) => Ok(EvalVal::Owned(AttrValue::Bool(
                store.get_attr(&uid, field).is_some(),
            ))),
            _ => Err(()),
        },
        Expr::Eq(a, b) => {
            let va = eval_expr(a, req, store)?.into_attr()?;
            let vb = eval_expr(b, req, store)?.into_attr()?;
            Ok(EvalVal::Owned(AttrValue::Bool(va == vb)))
        }
        Expr::Lt(a, b) => {
            let va = eval_expr(a, req, store)?.into_attr()?;
            let vb = eval_expr(b, req, store)?.into_attr()?;
            match (va, vb) {
                (AttrValue::Long(x), AttrValue::Long(y)) => Ok(EvalVal::Owned(AttrValue::Bool(x < y))),
                _ => Err(()),
            }
        }
        Expr::Le(a, b) => {
            let va = eval_expr(a, req, store)?.into_attr()?;
            let vb = eval_expr(b, req, store)?.into_attr()?;
            match (va, vb) {
                (AttrValue::Long(x), AttrValue::Long(y)) => Ok(EvalVal::Owned(AttrValue::Bool(x <= y))),
                _ => Err(()),
            }
        }
        Expr::In(a, b) => {
            let va = eval_expr(a, req, store)?.into_attr()?;
            let vb = eval_expr(b, req, store)?.into_attr()?;
            let AttrValue::Entity(child) = va else {
                return Err(());
            };
            match vb {
                AttrValue::Entity(anc) => Ok(EvalVal::Owned(AttrValue::Bool(store.is_in(&child, &anc)))),
                AttrValue::Set(items) => {
                    let mut hit = false;
                    for item in items {
                        let AttrValue::Entity(anc) = item else {
                            return Err(());
                        };
                        if store.is_in(&child, &anc) {
                            hit = true;
                        }
                    }
                    Ok(EvalVal::Owned(AttrValue::Bool(hit)))
                }
                _ => Err(()),
            }
        }
        Expr::Contains(set_expr, elem_expr) => {
            let vs = eval_expr(set_expr, req, store)?.into_attr()?;
            let ve = eval_expr(elem_expr, req, store)?.into_attr()?;
            let AttrValue::Set(items) = vs else {
                return Err(());
            };
            Ok(EvalVal::Owned(AttrValue::Bool(items.iter().any(|x| x == &ve))))
        }
        Expr::IpInRange(ip_expr, cidr_expr) => {
            let vip = eval_expr(ip_expr, req, store)?.into_attr()?;
            let vcidr = eval_expr(cidr_expr, req, store)?.into_attr()?;
            match (vip, vcidr) {
                (AttrValue::IpAddr(ip), AttrValue::IpCidr { network, mask }) => {
                    Ok(EvalVal::Owned(AttrValue::Bool((ip & mask) == network)))
                }
                _ => Err(()),
            }
        }
        Expr::And(a, b) => {
            let va = eval_expr(a, req, store)?.into_attr()?;
            let AttrValue::Bool(ba) = va else {
                return Err(());
            };
            if !ba {
                return Ok(EvalVal::Owned(AttrValue::Bool(false)));
            }
            let vb = eval_expr(b, req, store)?.into_attr()?;
            let AttrValue::Bool(bb) = vb else {
                return Err(());
            };
            Ok(EvalVal::Owned(AttrValue::Bool(bb)))
        }
        Expr::Or(a, b) => {
            let va = eval_expr(a, req, store)?.into_attr()?;
            let AttrValue::Bool(ba) = va else {
                return Err(());
            };
            if ba {
                return Ok(EvalVal::Owned(AttrValue::Bool(true)));
            }
            let vb = eval_expr(b, req, store)?.into_attr()?;
            let AttrValue::Bool(bb) = vb else {
                return Err(());
            };
            Ok(EvalVal::Owned(AttrValue::Bool(bb)))
        }
        Expr::Not(a) => {
            let va = eval_expr(a, req, store)?.into_attr()?;
            let AttrValue::Bool(ba) = va else {
                return Err(());
            };
            Ok(EvalVal::Owned(AttrValue::Bool(!ba)))
        }
    }
}

fn eval_bool(expr: &Expr, req: &AuthRequest, store: &EntityStore) -> Result<bool, ()> {
    match eval_expr(expr, req, store)?.into_attr()? {
        AttrValue::Bool(b) => Ok(b),
        _ => Err(()),
    }
}

pub fn authorize(req: &AuthRequest, policies: &[Policy], store: &EntityStore) -> AuthResponse {
    let mut permits = Vec::new();
    let mut forbids = Vec::new();
    let mut errors = 0u32;

    for (idx, p) in policies.iter().enumerate() {
        if !match_scope(&p.principal, &req.principal, store) {
            continue;
        }
        if !match_action(&p.action, &req.action, store) {
            continue;
        }
        if !match_scope(&p.resource, &req.resource, store) {
            continue;
        }

        let mut applies = true;
        if let Some(ref w) = p.when {
            match eval_bool(w, req, store) {
                Ok(true) => {}
                Ok(false) => applies = false,
                Err(()) => {
                    errors += 1;
                    applies = false;
                }
            }
        }
        if applies {
            if let Some(ref u) = p.unless {
                match eval_bool(u, req, store) {
                    Ok(false) => {}
                    Ok(true) => applies = false,
                    Err(()) => {
                        errors += 1;
                        applies = false;
                    }
                }
            }
        }

        if applies {
            match p.effect {
                Effect::Permit => permits.push(idx),
                Effect::Forbid => forbids.push(idx),
            }
        }
    }

    let decision = if !permits.is_empty() && forbids.is_empty() {
        Decision::Allow
    } else {
        Decision::Deny
    };

    AuthResponse {
        decision,
        determining_permits: permits,
        determining_forbids: forbids,
        eval_errors: errors,
    }
}
