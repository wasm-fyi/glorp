use alloc::boxed::Box;
use alloc::collections::BTreeMap;
use alloc::string::String;
use alloc::vec::Vec;

use crate::ast::*;
use crate::types::*;

#[derive(Clone)]
pub struct FunctorClosure {
    pub fun_stamp: Stamp,
    pub param_name: String,
    pub arg_sig: Option<SemSig>, // None => generative ()
    pub body_ast: ModExpr,
    pub captured: ModEnvSnapshot,
}

#[derive(Clone, Default)]
pub struct ModEnvSnapshot {
    pub mods: BTreeMap<String, SemSig>,
    pub mod_types: BTreeMap<String, SemSig>,
    pub functors: BTreeMap<Stamp, FunctorClosure>,
}

pub struct Elaborator {
    pub tenv: TypeEnv,
    pub mods: BTreeMap<String, SemSig>,
    pub mod_types: BTreeMap<String, SemSig>,
    pub vals: BTreeMap<String, TypeScheme>,
    pub functors: BTreeMap<Stamp, FunctorClosure>,
    /// Applicative functor cache: (functor_stamp, arg_env_stamp) -> elaborated result SemSig
    pub applicative_cache: BTreeMap<(Stamp, Stamp), SemSig>,
    pub stamp_remap_hits: u32,
    pub generative_calls: u32,
    pub subsumption_checks: u32,
    pub with_type_rewrites: u32,
}

impl Elaborator {
    pub fn new() -> Self {
        Self {
            tenv: TypeEnv::new(),
            mods: BTreeMap::new(),
            mod_types: BTreeMap::new(),
            vals: BTreeMap::new(),
            functors: BTreeMap::new(),
            applicative_cache: BTreeMap::new(),
            stamp_remap_hits: 0,
            generative_calls: 0,
            subsumption_checks: 0,
            with_type_rewrites: 0,
        }
    }

    fn snapshot(&self) -> ModEnvSnapshot {
        ModEnvSnapshot {
            mods: self.mods.clone(),
            mod_types: self.mod_types.clone(),
            functors: self.functors.clone(),
        }
    }

    fn restore(&mut self, snap: ModEnvSnapshot) {
        self.mods = snap.mods;
        self.mod_types = snap.mod_types;
        self.functors = snap.functors;
    }

    fn lookup_mod_path<'a>(&self, path: &ModPath, local: Option<&'a SemStructSig>) -> Result<SemSig, &'static str> {
        if path.0.is_empty() {
            return Err("empty module path");
        }
        let first = &path.0[0];
        let mut cur: SemSig = if let Some(loc) = local {
            if let Some(m) = loc.modules.get(first) {
                m.clone()
            } else if let Some(m) = self.mods.get(first) {
                m.clone()
            } else {
                return Err("unbound module");
            }
        } else if let Some(m) = self.mods.get(first) {
            m.clone()
        } else {
            return Err("unbound module");
        };

        for seg in &path.0[1..] {
            match cur {
                SemSig::Struct(s) => {
                    cur = s.modules.get(seg).cloned().ok_or("unbound submodule")?;
                }
                SemSig::Functor(_) => return Err("cannot project from functor"),
            }
        }
        Ok(cur)
    }

    fn resolve_type_expr(
        &self,
        te: &TypeExpr,
        tparams: &[String],
        local: Option<&SemStructSig>,
    ) -> Result<SemTy, &'static str> {
        match te {
            TypeExpr::Int => Ok(SemTy::Int),
            TypeExpr::Bool => Ok(SemTy::Bool),
            TypeExpr::Str => Ok(SemTy::Str),
            TypeExpr::Unit => Ok(SemTy::Unit),
            TypeExpr::Var(v) => {
                for (idx, p) in tparams.iter().enumerate() {
                    if p == v {
                        return Ok(SemTy::GenVar(idx as u32));
                    }
                }
                Ok(SemTy::GenVar(0))
            }
            TypeExpr::Arrow(a, b) => Ok(SemTy::Arrow(
                Box::new(self.resolve_type_expr(a, tparams, local)?),
                Box::new(self.resolve_type_expr(b, tparams, local)?),
            )),
            TypeExpr::Tuple(ts) => {
                let mut out = Vec::with_capacity(ts.len());
                for t in ts {
                    out.push(self.resolve_type_expr(t, tparams, local)?);
                }
                Ok(SemTy::Tuple(out))
            }
            TypeExpr::Constr(mp, name, args) => {
                let mut sem_args = Vec::with_capacity(args.len());
                for a in args {
                    sem_args.push(self.resolve_type_expr(a, tparams, local)?);
                }
                if mp.0.is_empty() {
                    if let Some(loc) = local {
                        if let Some(td) = loc.types.get(name) {
                            if td.arity != sem_args.len() {
                                return Err("type arity mismatch");
                            }
                            if let Some((ref params, ref body)) = td.manifest {
                                return Ok(subst_gen_vars(body, params, &sem_args));
                            }
                            return Ok(SemTy::Nominal(td.stamp, sem_args));
                        }
                    }
                    // Builtin fallback if single identifier like `list` or `ref`
                    return Err("unbound local type");
                }
                let target_sig = self.lookup_mod_path(mp, local)?;
                match target_sig {
                    SemSig::Struct(s) => {
                        let td = s.types.get(name).ok_or("unbound type in module")?;
                        if td.arity != sem_args.len() {
                            return Err("type arity mismatch");
                        }
                        if let Some((ref params, ref body)) = td.manifest {
                            Ok(subst_gen_vars(body, params, &sem_args))
                        } else {
                            Ok(SemTy::Nominal(td.stamp, sem_args))
                        }
                    }
                    SemSig::Functor(_) => Err("cannot project type from functor"),
                }
            }
        }
    }

    pub fn eval_sig_expr(&mut self, expr: &SigExpr) -> Result<SemSig, &'static str> {
        match expr {
            SigExpr::Named(name) => self
                .mod_types
                .get(name)
                .cloned()
                .ok_or("unbound module type"),
            SigExpr::Struct(items) => {
                let mut s = SemStructSig {
                    stamp: self.tenv.fresh_stamp(),
                    ..Default::default()
                };
                for it in items {
                    match it {
                        SigItem::TypeDecl { name, params, manifest } => {
                            let stamp = self.tenv.fresh_stamp();
                            let man = if let Some(mte) = manifest {
                                let sty = self.resolve_type_expr(mte, params, Some(&s))?;
                                let pids: Vec<u32> = (0..params.len() as u32).collect();
                                self.tenv.manifest_defs.insert(stamp, (pids.clone(), sty.clone()));
                                Some((pids, sty))
                            } else {
                                None
                            };
                            s.types.insert(
                                name.clone(),
                                TypeDeclSem {
                                    stamp,
                                    arity: params.len(),
                                    manifest: man,
                                },
                            );
                        }
                        SigItem::ValDecl { name, ty } => {
                            // Collect free TypeExpr::Var names in order
                            let mut vars = Vec::new();
                            collect_ty_vars(ty, &mut vars);
                            let sem_ty = self.resolve_type_expr(ty, &vars, Some(&s))?;
                            s.vals.insert(
                                name.clone(),
                                TypeScheme {
                                    quant_count: vars.len() as u32,
                                    body: sem_ty,
                                },
                            );
                        }
                        SigItem::ModuleDecl { name, sig } => {
                            let mut sub = self.eval_sig_expr(sig)?;
                            freshen_sig_stamps(&mut self.tenv, &mut sub);
                            s.modules.insert(name.clone(), sub);
                        }
                    }
                }
                Ok(SemSig::Struct(s))
            }
            SigExpr::Functor { param, arg_sig, body } => {
                let arg = match arg_sig {
                    Some(asig) => Some(Box::new(self.eval_sig_expr(asig)?)),
                    None => None,
                };
                Ok(SemSig::Functor(SemFunctorSig {
                    fun_stamp: self.tenv.fresh_stamp(),
                    param_name: param.clone(),
                    arg_sig: arg,
                    body_ast: (**body).clone(),
                    captured_env_types: self.mods.clone(),
                    captured_mod_types: self.mod_types.clone(),
                }))
            }
            SigExpr::WithType { base, path, params, ty, destructive } => {
                self.with_type_rewrites += 1;
                let mut base_sig = self.eval_sig_expr(base)?;
                let rhs_ty = self.resolve_type_expr(ty, params, None)?;
                let pids: Vec<u32> = (0..params.len() as u32).collect();
                let mut stamp_remap = BTreeMap::new();
                apply_with_type(&mut base_sig, path, &pids, &rhs_ty, *destructive, &mut stamp_remap)?;
                if !stamp_remap.is_empty() {
                    rewrite_sig_stamps(&mut base_sig, &stamp_remap, &pids, &rhs_ty);
                }
                Ok(base_sig)
            }
            SigExpr::WithModule { base, path, target } => {
                self.with_type_rewrites += 1;
                let mut base_sig = self.eval_sig_expr(base)?;
                let target_sig = self.lookup_mod_path(target, None)?;
                let mut stamp_remap = BTreeMap::new();
                apply_with_module(&mut base_sig, path, &target_sig, &mut stamp_remap)?;
                if !stamp_remap.is_empty() {
                    rewrite_sig_stamps(&mut base_sig, &stamp_remap, &[], &SemTy::Unit);
                }
                Ok(base_sig)
            }
        }
    }

    pub fn check_sub_sig(&mut self, actual: &SemSig, expected: &SemSig) -> Result<(), &'static str> {
        self.subsumption_checks += 1;
        match (actual, expected) {
            (SemSig::Struct(act), SemSig::Struct(exp)) => {
                // 1. Every type in expected must exist in actual and match manifest/arity
                let mut stamp_map = BTreeMap::new();
                for (tname, etd) in &exp.types {
                    let atd = act.types.get(tname).ok_or("missing type in structure")?;
                    if atd.arity != etd.arity {
                        return Err("type arity mismatch in signature match");
                    }
                    stamp_map.insert(etd.stamp, atd.stamp);
                    if let Some((ref ep, ref ebody)) = etd.manifest {
                        let mapped_ebody = remap_stamps_ty(ebody, &stamp_map);
                        let lhs = match atd.manifest {
                            Some((ref ap, ref abody)) => {
                                let args: Vec<SemTy> = (0..ep.len() as u32).map(SemTy::GenVar).collect();
                                subst_gen_vars(abody, ap, &args)
                            }
                            None => {
                                let args: Vec<SemTy> = (0..etd.arity as u32).map(SemTy::GenVar).collect();
                                SemTy::Nominal(atd.stamp, args)
                            }
                        };
                        self.tenv.unify(&lhs, &mapped_ebody)?;
                    }
                }
                // 2. Every value in expected must exist in actual with compatible scheme
                for (vname, esch) in &exp.vals {
                    let asch = act.vals.get(vname).ok_or("missing value in structure")?;
                    let mapped_exp_body = remap_stamps_ty(&esch.body, &stamp_map);
                    let exp_rigid = SemTy::Arrow(
                        Box::new(SemTy::Unit),
                        Box::new(mapped_exp_body),
                    );
                    let act_inst = SemTy::Arrow(
                        Box::new(SemTy::Unit),
                        Box::new(self.tenv.instantiate(asch)),
                    );
                    self.tenv.unify(&act_inst, &exp_rigid)?;
                }
                // 3. Every submodule in expected must exist in actual and satisfy sub-sig
                for (mname, esub) in &exp.modules {
                    let asub = act.modules.get(mname).ok_or("missing submodule in structure")?;
                    self.check_sub_sig(asub, esub)?;
                }
                Ok(())
            }
            (SemSig::Functor(af), SemSig::Functor(ef)) => {
                match (&af.arg_sig, &ef.arg_sig) {
                    (Some(a_arg), Some(e_arg)) => {
                        // Contravariant parameter check: expected arg <: actual arg
                        self.check_sub_sig(e_arg, a_arg)?;
                        // Covariant result check using expected arg bound to param
                        let snap = self.snapshot();
                        self.mods.insert(af.param_name.clone(), (**e_arg).clone());
                        let a_body = self.eval_sig_expr(&af.body_ast)?;
                        self.restore(snap);

                        let snap2 = self.snapshot();
                        self.mods.insert(ef.param_name.clone(), (**e_arg).clone());
                        let e_body = self.eval_sig_expr(&ef.body_ast)?;
                        self.restore(snap2);

                        self.check_sub_sig(&a_body, &e_body)
                    }
                    (None, None) => {
                        let a_body = self.eval_sig_expr(&af.body_ast)?;
                        let e_body = self.eval_sig_expr(&ef.body_ast)?;
                        self.check_sub_sig(&a_body, &e_body)
                    }
                    _ => Err("applicative vs generative functor signature mismatch"),
                }
            }
            _ => Err("structure vs functor mismatch"),
        }
    }

    pub fn eval_mod_expr(&mut self, expr: &ModExpr) -> Result<SemSig, &'static str> {
        match expr {
            ModExpr::Path(mp) => self.lookup_mod_path(mp, None),
            ModExpr::Struct(items) => {
                let mut s = SemStructSig {
                    stamp: self.tenv.fresh_stamp(),
                    ..Default::default()
                };
                let snap = self.snapshot();
                let saved_vals = self.vals.clone();

                for it in items {
                    match it {
                        StructItem::TypeDef { name, params, ty } => {
                            let stamp = self.tenv.fresh_stamp();
                            let sem_ty = self.resolve_type_expr(ty, params, Some(&s))?;
                            let pids: Vec<u32> = (0..params.len() as u32).collect();
                            self.tenv.manifest_defs.insert(stamp, (pids.clone(), sem_ty.clone()));
                            s.types.insert(
                                name.clone(),
                                TypeDeclSem {
                                    stamp,
                                    arity: params.len(),
                                    manifest: Some((pids, sem_ty)),
                                },
                            );
                        }
                        StructItem::ValDef { name, expr } => {
                            let inf_ty = self.infer_expr(expr, Some(&s))?;
                            let zonked = self.tenv.zonk(&inf_ty);
                            let sch = generalize(&zonked);
                            self.vals.insert(name.clone(), sch.clone());
                            s.vals.insert(name.clone(), sch);
                        }
                        StructItem::ModuleTypeDef { name, sig } => {
                            let ev = self.eval_sig_expr(sig)?;
                            self.mod_types.insert(name.clone(), ev);
                        }
                        StructItem::ModuleDef { name, sig_annot, module } => {
                            let m_sem = self.eval_mod_expr(module)?;
                            let final_sem = if let Some(sa) = sig_annot {
                                let target = self.eval_sig_expr(sa)?;
                                self.check_sub_sig(&m_sem, &target)?;
                                seal_sig(&mut self.tenv, &m_sem, &target)
                            } else {
                                m_sem
                            };
                            self.mods.insert(name.clone(), final_sem.clone());
                            s.modules.insert(name.clone(), final_sem);
                        }
                    }
                }
                self.restore(snap);
                self.vals = saved_vals;
                Ok(SemSig::Struct(s))
            }
            ModExpr::Functor { param, arg_sig, body } => {
                let fun_stamp = self.tenv.fresh_stamp();
                let arg_sem = match arg_sig {
                    Some(asig) => Some(self.eval_sig_expr(asig)?),
                    None => None,
                };
                let clos = FunctorClosure {
                    fun_stamp,
                    param_name: param.clone(),
                    arg_sig: arg_sem.clone(),
                    body_ast: (**body).clone(),
                    captured: self.snapshot(),
                };
                self.functors.insert(fun_stamp, clos);

                // Synthesize a functor signature representing this functor
                let body_sig_ast = match &**body {
                    ModExpr::Seal(_, s) => s.clone(),
                    _ => SigExpr::Struct(Vec::new()),
                };
                Ok(SemSig::Functor(SemFunctorSig {
                    fun_stamp,
                    param_name: param.clone(),
                    arg_sig: arg_sem.map(Box::new),
                    body_ast: body_sig_ast,
                    captured_env_types: self.mods.clone(),
                    captured_mod_types: self.mod_types.clone(),
                }))
            }
            ModExpr::App(fun_mod, arg_opt) => {
                let f_sig = self.eval_mod_expr(fun_mod)?;
                let fun_stamp = match f_sig {
                    SemSig::Functor(ref fs) => fs.fun_stamp,
                    SemSig::Struct(_) => return Err("cannot apply non-functor module"),
                };
                let clos = self.functors.get(&fun_stamp).cloned().ok_or("missing functor closure")?;
                match (&clos.arg_sig, arg_opt) {
                    (Some(expected_arg_sig), Some(arg_expr)) => {
                        let actual_arg_sig = self.eval_mod_expr(arg_expr)?;
                        self.check_sub_sig(&actual_arg_sig, expected_arg_sig)?;
                        let arg_stamp = sig_stamp(&actual_arg_sig);
                        // Applicative identity: if arg is path/memoized, return identical cached stamps!
                        let is_path_arg = matches!(&**arg_expr, ModExpr::Path(_));
                        if is_path_arg {
                            if let Some(cached) = self.applicative_cache.get(&(fun_stamp, arg_stamp)).cloned() {
                                self.stamp_remap_hits += 1;
                                return Ok(cached);
                            }
                        }
                        let snap = self.snapshot();
                        self.restore(clos.captured.clone());
                        self.mods.insert(clos.param_name.clone(), actual_arg_sig);
                        let res = self.eval_mod_expr(&clos.body_ast)?;
                        let new_functors = self.functors.clone();
                        self.restore(snap);
                        for (k, v) in new_functors {
                            self.functors.insert(k, v);
                        }
                        if is_path_arg {
                            self.applicative_cache.insert((fun_stamp, arg_stamp), res.clone());
                        }
                        Ok(res)
                    }
                    (None, None) => {
                        // Generative functor application: fresh stamps every time!
                        self.generative_calls += 1;
                        let snap = self.snapshot();
                        self.restore(clos.captured.clone());
                        let res = self.eval_mod_expr(&clos.body_ast)?;
                        let new_functors = self.functors.clone();
                        self.restore(snap);
                        for (k, v) in new_functors {
                            self.functors.insert(k, v);
                        }
                        Ok(res)
                    }
                    _ => Err("applicative vs generative functor application mismatch"),
                }
            }
            ModExpr::Seal(inner, sig_ast) => {
                let m_sem = self.eval_mod_expr(inner)?;
                let target_sig = self.eval_sig_expr(sig_ast)?;
                self.check_sub_sig(&m_sem, &target_sig)?;
                Ok(seal_sig(&mut self.tenv, &m_sem, &target_sig))
            }
            ModExpr::LetMod { name, rhs, body } => {
                let r = self.eval_mod_expr(rhs)?;
                let snap = self.snapshot();
                self.mods.insert(name.clone(), r);
                let b = self.eval_mod_expr(body);
                self.restore(snap);
                b
            }
        }
    }

    pub fn infer_expr(&mut self, expr: &Expr, local: Option<&SemStructSig>) -> Result<SemTy, &'static str> {
        match expr {
            Expr::IntLit(_) => Ok(SemTy::Int),
            Expr::BoolLit(_) => Ok(SemTy::Bool),
            Expr::UnitLit => Ok(SemTy::Unit),
            Expr::Var(name) => {
                if let Some(loc) = local {
                    if let Some(sch) = loc.vals.get(name) {
                        return Ok(self.tenv.instantiate(sch));
                    }
                }
                if let Some(sch) = self.vals.get(name) {
                    Ok(self.tenv.instantiate(sch))
                } else {
                    Err("unbound variable")
                }
            }
            Expr::Path(mp, vname) => {
                let m = self.lookup_mod_path(mp, local)?;
                match m {
                    SemSig::Struct(s) => {
                        let sch = s.vals.get(vname).ok_or("unbound value in module")?;
                        Ok(self.tenv.instantiate(sch))
                    }
                    SemSig::Functor(_) => Err("cannot project value from functor"),
                }
            }
            Expr::Lam(param, pty_opt, body) => {
                let pty = match pty_opt {
                    Some(te) => self.resolve_type_expr(te, &[], local)?,
                    None => self.tenv.fresh_uvar(),
                };
                let old = self.vals.insert(
                    param.clone(),
                    TypeScheme { quant_count: 0, body: pty.clone() },
                );
                let rty = self.infer_expr(body, local)?;
                if let Some(prev) = old {
                    self.vals.insert(param.clone(), prev);
                } else {
                    self.vals.remove(param);
                }
                Ok(SemTy::Arrow(Box::new(pty), Box::new(rty)))
            }
            Expr::App(f, a) => {
                let fty = self.infer_expr(f, local)?;
                let aty = self.infer_expr(a, local)?;
                let rty = self.tenv.fresh_uvar();
                let expected = SemTy::Arrow(Box::new(aty), Box::new(rty.clone()));
                self.tenv.unify(&fty, &expected)?;
                Ok(self.tenv.zonk(&rty))
            }
            Expr::Let(name, rhs, body) => {
                let rty = self.infer_expr(rhs, local)?;
                let z = self.tenv.zonk(&rty);
                let sch = generalize(&z);
                let old = self.vals.insert(name.clone(), sch);
                let bty = self.infer_expr(body, local);
                if let Some(prev) = old {
                    self.vals.insert(name.clone(), prev);
                } else {
                    self.vals.remove(name);
                }
                bty
            }
            Expr::Tuple(elems) => {
                let mut ts = Vec::with_capacity(elems.len());
                for e in elems {
                    ts.push(self.infer_expr(e, local)?);
                }
                Ok(SemTy::Tuple(ts))
            }
            Expr::Proj(tup, idx) => {
                let tty = self.infer_expr(tup, local)?;
                match self.tenv.zonk(&tty) {
                    SemTy::Tuple(ts) => ts.get(*idx).cloned().ok_or("tuple proj out of range"),
                    _ => Err("projection on non-tuple"),
                }
            }
            Expr::If(c, t, e) => {
                let cty = self.infer_expr(c, local)?;
                self.tenv.unify(&cty, &SemTy::Bool)?;
                let tty = self.infer_expr(t, local)?;
                let ety = self.infer_expr(e, local)?;
                self.tenv.unify(&tty, &ety)?;
                Ok(self.tenv.zonk(&tty))
            }
            Expr::Add(a, b) => {
                let ta = self.infer_expr(a, local)?;
                let tb = self.infer_expr(b, local)?;
                self.tenv.unify(&ta, &SemTy::Int)?;
                self.tenv.unify(&tb, &SemTy::Int)?;
                Ok(SemTy::Int)
            }
            Expr::Eq(a, b) => {
                let ta = self.infer_expr(a, local)?;
                let tb = self.infer_expr(b, local)?;
                self.tenv.unify(&ta, &tb)?;
                Ok(SemTy::Bool)
            }
            Expr::Annot(e, te) => {
                let inf = self.infer_expr(e, local)?;
                let ann = self.resolve_type_expr(te, &[], local)?;
                self.tenv.unify(&inf, &ann)?;
                Ok(self.tenv.zonk(&ann))
            }
        }
    }

    pub fn run_program(&mut self, prog: &Program) -> Result<Vec<SemTy>, &'static str> {
        let mut checked = Vec::new();
        for item in &prog.items {
            match item {
                TopItem::ModType { name, sig } => {
                    let s = self.eval_sig_expr(sig)?;
                    self.mod_types.insert(name.clone(), s);
                }
                TopItem::Mod { name, sig, expr } => {
                    let m = self.eval_mod_expr(expr)?;
                    let final_m = if let Some(sa) = sig {
                        let ts = self.eval_sig_expr(sa)?;
                        self.check_sub_sig(&m, &ts)?;
                        seal_sig(&mut self.tenv, &m, &ts)
                    } else {
                        m
                    };
                    self.mods.insert(name.clone(), final_m);
                }
                TopItem::ValCheck { name: _, expr } => {
                    let ty = self.infer_expr(expr, None)?;
                    checked.push(self.tenv.zonk(&ty));
                }
            }
        }
        Ok(checked)
    }
}

fn freshen_sig_stamps(tenv: &mut TypeEnv, sig: &mut SemSig) {
    let mut remap = BTreeMap::new();
    collect_fresh_stamps(tenv, sig, &mut remap);
    apply_stamp_remap_sig(tenv, sig, &remap);
}

fn collect_fresh_stamps(tenv: &mut TypeEnv, sig: &SemSig, remap: &mut BTreeMap<Stamp, Stamp>) {
    if let SemSig::Struct(s) = sig {
        for td in s.types.values() {
            if td.manifest.is_none() {
                remap.insert(td.stamp, tenv.fresh_stamp());
            }
        }
        for sub in s.modules.values() {
            collect_fresh_stamps(tenv, sub, remap);
        }
    }
}

fn apply_stamp_remap_sig(tenv: &mut TypeEnv, sig: &mut SemSig, remap: &BTreeMap<Stamp, Stamp>) {
    if let SemSig::Struct(s) = sig {
        s.stamp = tenv.fresh_stamp();
        for td in s.types.values_mut() {
            if let Some(&ns) = remap.get(&td.stamp) {
                td.stamp = ns;
            }
            if let Some((ref params, ref mut body)) = td.manifest {
                *body = remap_stamps_ty(body, remap);
                tenv.manifest_defs.insert(td.stamp, (params.clone(), body.clone()));
            }
        }
        for vs in s.vals.values_mut() {
            vs.body = remap_stamps_ty(&vs.body, remap);
        }
        for sub in s.modules.values_mut() {
            apply_stamp_remap_sig(tenv, sub, remap);
        }
    }
}
fn sig_stamp(s: &SemSig) -> Stamp {
    match s {
        SemSig::Struct(st) => st.stamp,
        SemSig::Functor(f) => f.fun_stamp,
    }
}

fn seal_sig(tenv: &mut TypeEnv, actual: &SemSig, target: &SemSig) -> SemSig {
    match (actual, target) {
        (SemSig::Struct(act), SemSig::Struct(tgt)) => {
            let mut sealed = SemStructSig {
                stamp: tenv.fresh_stamp(),
                ..Default::default()
            };
            let mut remap = BTreeMap::new();
            for (tname, tdecl) in &tgt.types {
                let new_stamp = tenv.fresh_stamp();
                remap.insert(tdecl.stamp, new_stamp);
                if let Some((ref params, ref body)) = tdecl.manifest {
                    let mbody = remap_stamps_ty(body, &remap);
                    tenv.manifest_defs.insert(new_stamp, (params.clone(), mbody.clone()));
                    sealed.types.insert(
                        tname.clone(),
                        TypeDeclSem {
                            stamp: new_stamp,
                            arity: tdecl.arity,
                            manifest: Some((params.clone(), mbody)),
                        },
                    );
                } else {
                    sealed.types.insert(
                        tname.clone(),
                        TypeDeclSem {
                            stamp: new_stamp,
                            arity: tdecl.arity,
                            manifest: None,
                        },
                    );
                }
            }
            for (vname, vsch) in &tgt.vals {
                sealed.vals.insert(
                    vname.clone(),
                    TypeScheme {
                        quant_count: vsch.quant_count,
                        body: remap_stamps_ty(&vsch.body, &remap),
                    },
                );
            }
            for (mname, msub) in &tgt.modules {
                let act_sub = act.modules.get(mname).unwrap_or(msub);
                sealed.modules.insert(mname.clone(), seal_sig(tenv, act_sub, msub));
            }
            SemSig::Struct(sealed)
        }
        (_, tgt) => tgt.clone(),
    }
}

fn collect_ty_vars(te: &TypeExpr, out: &mut Vec<String>) {
    match te {
        TypeExpr::Var(v) => {
            if !out.contains(v) {
                out.push(v.clone());
            }
        }
        TypeExpr::Arrow(a, b) => {
            collect_ty_vars(a, out);
            collect_ty_vars(b, out);
        }
        TypeExpr::Tuple(ts) => {
            for t in ts {
                collect_ty_vars(t, out);
            }
        }
        TypeExpr::Constr(_, _, args) => {
            for a in args {
                collect_ty_vars(a, out);
            }
        }
        _ => {}
    }
}

fn generalize(ty: &SemTy) -> TypeScheme {
    let mut vars = Vec::new();
    collect_sem_vars(ty, &mut vars);
    if vars.is_empty() {
        return TypeScheme { quant_count: 0, body: ty.clone() };
    }
    let body = replace_vars_with_gen(ty, &vars);
    TypeScheme {
        quant_count: vars.len() as u32,
        body,
    }
}

fn collect_sem_vars(ty: &SemTy, out: &mut Vec<u32>) {
    match ty {
        SemTy::Var(id) => {
            if !out.contains(id) {
                out.push(*id);
            }
        }
        SemTy::Arrow(a, b) => {
            collect_sem_vars(a, out);
            collect_sem_vars(b, out);
        }
        SemTy::Tuple(ts) => {
            for t in ts {
                collect_sem_vars(t, out);
            }
        }
        SemTy::Nominal(_, args) => {
            for a in args {
                collect_sem_vars(a, out);
            }
        }
        _ => {}
    }
}

fn replace_vars_with_gen(ty: &SemTy, vars: &[u32]) -> SemTy {
    match ty {
        SemTy::Var(id) => {
            if let Some(pos) = vars.iter().position(|v| v == id) {
                SemTy::GenVar(pos as u32)
            } else {
                SemTy::Var(*id)
            }
        }
        SemTy::Arrow(a, b) => SemTy::Arrow(
            Box::new(replace_vars_with_gen(a, vars)),
            Box::new(replace_vars_with_gen(b, vars)),
        ),
        SemTy::Tuple(ts) => SemTy::Tuple(ts.iter().map(|t| replace_vars_with_gen(t, vars)).collect()),
        SemTy::Nominal(s, args) => SemTy::Nominal(
            *s,
            args.iter().map(|a| replace_vars_with_gen(a, vars)).collect(),
        ),
        other => other.clone(),
    }
}

fn apply_with_type(
    sig: &mut SemSig,
    path: &[String],
    pids: &[u32],
    rhs: &SemTy,
    destructive: bool,
    stamp_remap: &mut BTreeMap<Stamp, SemTy>,
) -> Result<(), &'static str> {
    if path.is_empty() {
        return Err("empty with type path");
    }
    match sig {
        SemSig::Struct(s) => {
            if path.len() == 1 {
                let tname = &path[0];
                let td = s.types.get_mut(tname).ok_or("type not found in signature for with type")?;
                if td.arity != pids.len() {
                    return Err("with type arity mismatch");
                }
                stamp_remap.insert(td.stamp, rhs.clone());
                if destructive {
                    s.types.remove(tname);
                } else {
                    td.manifest = Some((pids.to_vec(), rhs.clone()));
                }
                Ok(())
            } else {
                let sub = s.modules.get_mut(&path[0]).ok_or("submodule not found in with type")?;
                apply_with_type(sub, &path[1..], pids, rhs, destructive, stamp_remap)
            }
        }
        SemSig::Functor(_) => Err("cannot apply with type to functor signature"),
    }
}

fn apply_with_module(
    sig: &mut SemSig,
    path: &[String],
    target: &SemSig,
    stamp_remap: &mut BTreeMap<Stamp, SemTy>,
) -> Result<(), &'static str> {
    if path.is_empty() {
        return Err("empty with module path");
    }
    match sig {
        SemSig::Struct(s) => {
            if path.len() == 1 {
                let old_sub = s.modules.get(&path[0]).ok_or("submodule not found for with module")?.clone();
                collect_mod_stamp_remap(&old_sub, target, stamp_remap);
                s.modules.insert(path[0].clone(), target.clone());
                Ok(())
            } else {
                let sub = s.modules.get_mut(&path[0]).ok_or("submodule not found")?;
                apply_with_module(sub, &path[1..], target, stamp_remap)
            }
        }
        SemSig::Functor(_) => Err("cannot apply with module to functor signature"),
    }
}

fn collect_mod_stamp_remap(old: &SemSig, new: &SemSig, remap: &mut BTreeMap<Stamp, SemTy>) {
    if let (SemSig::Struct(o), SemSig::Struct(n)) = (old, new) {
        for (tname, otd) in &o.types {
            if let Some(ntd) = n.types.get(tname) {
                if let Some((ref np, ref nbody)) = ntd.manifest {
                    if np.is_empty() {
                        remap.insert(otd.stamp, nbody.clone());
                        continue;
                    }
                }
                let args: Vec<SemTy> = (0..ntd.arity as u32).map(SemTy::GenVar).collect();
                remap.insert(otd.stamp, SemTy::Nominal(ntd.stamp, args));
            }
        }
        for (mname, osub) in &o.modules {
            if let Some(nsub) = n.modules.get(mname) {
                collect_mod_stamp_remap(osub, nsub, remap);
            }
        }
    }
}

fn rewrite_sig_stamps(
    sig: &mut SemSig,
    map: &BTreeMap<Stamp, SemTy>,
    pids: &[u32],
    _rhs: &SemTy,
) {
    match sig {
        SemSig::Struct(s) => {
            for td in s.types.values_mut() {
                if let Some((ref mut tp, ref mut tb)) = td.manifest {
                    *tb = expand_stamp_ty(tb, map, tp);
                }
            }
            for vs in s.vals.values_mut() {
                vs.body = expand_stamp_ty(&vs.body, map, pids);
            }
            for sub in s.modules.values_mut() {
                rewrite_sig_stamps(sub, map, pids, _rhs);
            }
        }
        SemSig::Functor(_) => {}
    }
}

fn expand_stamp_ty(ty: &SemTy, map: &BTreeMap<Stamp, SemTy>, _pids: &[u32]) -> SemTy {
    match ty {
        SemTy::Nominal(st, args) => {
            let nargs: Vec<SemTy> = args.iter().map(|a| expand_stamp_ty(a, map, _pids)).collect();
            if let Some(rep) = map.get(st) {
                let ids: Vec<u32> = (0..nargs.len() as u32).collect();
                subst_gen_vars(rep, &ids, &nargs)
            } else {
                SemTy::Nominal(*st, nargs)
            }
        }
        SemTy::Arrow(a, b) => SemTy::Arrow(
            Box::new(expand_stamp_ty(a, map, _pids)),
            Box::new(expand_stamp_ty(b, map, _pids)),
        ),
        SemTy::Tuple(ts) => SemTy::Tuple(ts.iter().map(|t| expand_stamp_ty(t, map, _pids)).collect()),
        other => other.clone(),
    }
}
