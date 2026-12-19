use crate::domain::{Closure, Env, Val};
use crate::nbe::{apply_clos, conv, eval, vapp, vnat_elim, vvar};
use crate::syntax::{Ix, Lvl, Name, Raw, Term};
use bumpalo::Bump;

#[derive(Clone)]
pub struct Ctx<'a> {
    pub env: &'a Env<'a>,
    pub types: Vec<(Name, &'a Val<'a>)>,
    pub lvl: Lvl,
}

impl<'a> Ctx<'a> {
    pub fn empty(arena: &'a Bump) -> Self {
        Self {
            env: arena.alloc(Env::Nil),
            types: Vec::new(),
            lvl: Lvl(0),
        }
    }

    pub fn bind(&self, arena: &'a Bump, name: Name, ty: &'a Val<'a>) -> Self {
        let mut next_types = self.types.clone();
        next_types.push((name, ty));
        let v = vvar(arena, self.lvl);
        Self {
            env: arena.alloc(Env::Cons(v, self.env)),
            types: next_types,
            lvl: Lvl(self.lvl.0 + 1),
        }
    }

    pub fn define(&self, arena: &'a Bump, name: Name, val: &'a Val<'a>, ty: &'a Val<'a>) -> Self {
        let mut next_types = self.types.clone();
        next_types.push((name, ty));
        Self {
            env: arena.alloc(Env::Cons(val, self.env)),
            types: next_types,
            lvl: Lvl(self.lvl.0 + 1),
        }
    }

    fn lookup_name(&self, name: Name) -> Option<(Ix, &'a Val<'a>)> {
        for (rev_i, (n, ty)) in self.types.iter().rev().enumerate() {
            if *n == name {
                return Some((Ix(rev_i as u32), *ty));
            }
        }
        None
    }
}

fn check_universe<'a>(v: &'a Val<'a>) -> Result<u32, &'static str> {
    match v {
        Val::VUniv(u) => Ok(*u),
        _ => Err("expected universe"),
    }
}

pub fn check<'a>(
    arena: &'a Bump,
    ctx: &Ctx<'a>,
    raw: &'a Raw<'a>,
    expected: &'a Val<'a>,
) -> Result<&'a Term<'a>, &'static str> {
    match (raw, expected) {
        (Raw::Lam(x, body), Val::VPi(dom, cod)) => {
            let next_ctx = ctx.bind(arena, *x, dom);
            let cod_val = apply_clos(arena, *cod, vvar(arena, ctx.lvl));
            let cbody = check(arena, &next_ctx, body, cod_val)?;
            Ok(arena.alloc(Term::Lam(cbody)))
        }
        (Raw::Pair(a, b), Val::VSigma(fst_ty, snd_clos)) => {
            let ca = check(arena, ctx, a, fst_ty)?;
            let va = eval(arena, ctx.env, ca);
            let snd_ty = apply_clos(arena, *snd_clos, va);
            let cb = check(arena, ctx, b, snd_ty)?;
            Ok(arena.alloc(Term::Pair(ca, cb)))
        }
        (Raw::Let(x, ty_r, val_r, body_r), _) => {
            let (cty, ty_u) = infer(arena, ctx, ty_r)?;
            let _ = check_universe(ty_u)?;
            let vty = eval(arena, ctx.env, cty);
            let cval = check(arena, ctx, val_r, vty)?;
            let vval = eval(arena, ctx.env, cval);
            let next_ctx = ctx.define(arena, *x, vval, vty);
            let cbody = check(arena, &next_ctx, body_r, expected)?;
            Ok(arena.alloc(Term::Let(cval, cbody)))
        }
        _ => {
            let (term, inferred) = infer(arena, ctx, raw)?;
            if !conv(arena, ctx.lvl, inferred, expected) {
                return Err("type mismatch");
            }
            Ok(term)
        }
    }
}

pub fn infer<'a>(
    arena: &'a Bump,
    ctx: &Ctx<'a>,
    raw: &'a Raw<'a>,
) -> Result<(&'a Term<'a>, &'a Val<'a>), &'static str> {
    match raw {
        Raw::Var(name) => {
            let (ix, ty) = ctx.lookup_name(*name).ok_or("unbound variable")?;
            Ok((arena.alloc(Term::Var(ix)), ty))
        }
        Raw::Univ(u) => Ok((arena.alloc(Term::Univ(*u)), arena.alloc(Val::VUniv(*u + 1)))),
        Raw::Pi(x, a, b) => {
            let (ca, ua_v) = infer(arena, ctx, a)?;
            let ua = check_universe(ua_v)?;
            let va = eval(arena, ctx.env, ca);
            let next_ctx = ctx.bind(arena, *x, va);
            let (cb, ub_v) = infer(arena, &next_ctx, b)?;
            let ub = check_universe(ub_v)?;
            Ok((arena.alloc(Term::Pi(ca, cb)), arena.alloc(Val::VUniv(ua.max(ub)))))
        }
        Raw::Sigma(x, a, b) => {
            let (ca, ua_v) = infer(arena, ctx, a)?;
            let ua = check_universe(ua_v)?;
            let va = eval(arena, ctx.env, ca);
            let next_ctx = ctx.bind(arena, *x, va);
            let (cb, ub_v) = infer(arena, &next_ctx, b)?;
            let ub = check_universe(ub_v)?;
            Ok((arena.alloc(Term::Sigma(ca, cb)), arena.alloc(Val::VUniv(ua.max(ub)))))
        }
        Raw::Lam(_, _) | Raw::Pair(_, _) => Err("cannot infer unannotated lambda/pair"),
        Raw::App(f, a) => {
            let (cf, fty) = infer(arena, ctx, f)?;
            match fty {
                Val::VPi(dom, cod) => {
                    let ca = check(arena, ctx, a, dom)?;
                    let va = eval(arena, ctx.env, ca);
                    let res_ty = apply_clos(arena, *cod, va);
                    Ok((arena.alloc(Term::App(cf, ca)), res_ty))
                }
                _ => Err("expected Pi type in application"),
            }
        }
        Raw::Fst(p) => {
            let (cp, pty) = infer(arena, ctx, p)?;
            match pty {
                Val::VSigma(fst_ty, _) => Ok((arena.alloc(Term::Fst(cp)), *fst_ty)),
                _ => Err("expected Sigma type in fst"),
            }
        }
        Raw::Snd(p) => {
            let (cp, pty) = infer(arena, ctx, p)?;
            match pty {
                Val::VSigma(_, snd_clos) => {
                    let vp = eval(arena, ctx.env, cp);
                    let fst_v = crate::nbe::vfst(arena, vp);
                    Ok((arena.alloc(Term::Snd(cp)), apply_clos(arena, *snd_clos, fst_v)))
                }
                _ => Err("expected Sigma type in snd"),
            }
        }
        Raw::Nat => Ok((arena.alloc(Term::Nat), arena.alloc(Val::VUniv(0)))),
        Raw::Zero => Ok((arena.alloc(Term::Zero), arena.alloc(Val::VNat))),
        Raw::Succ(k) => {
            let ck = check(arena, ctx, k, arena.alloc(Val::VNat))?;
            Ok((arena.alloc(Term::Succ(ck)), arena.alloc(Val::VNat)))
        }
        Raw::NatElim(p_r, z_r, s_r, n_r) => {
            // P : Nat -> U
            let p_ty = arena.alloc(Val::VPi(
                arena.alloc(Val::VNat),
                Closure {
                    env: arena.alloc(Env::Nil),
                    body: arena.alloc(Term::Univ(0)),
                },
            ));
            let cp = check(arena, ctx, p_r, p_ty)?;
            let vp = eval(arena, ctx.env, cp);
            let z_ty = vapp(arena, vp, arena.alloc(Val::VZero));
            let cz = check(arena, ctx, z_r, z_ty)?;

            // s : Pi (k:Nat). P k -> P (Succ k)
            let s_body = arena.alloc(Term::Pi(
                arena.alloc(Term::App(
                    arena.alloc(Term::Var(Ix(0))), // wait: build semantic Pi directly below
                    arena.alloc(Term::Zero),
                )),
                arena.alloc(Term::Univ(0)),
            ));
            let _ = s_body;
            let s_ty = build_nat_step_ty(arena, vp);
            let cs = check(arena, ctx, s_r, s_ty)?;
            let cn = check(arena, ctx, n_r, arena.alloc(Val::VNat))?;
            let vn = eval(arena, ctx.env, cn);
            let _ = vnat_elim;
            Ok((arena.alloc(Term::NatElim(cp, cz, cs, cn)), vapp(arena, vp, vn)))
        }
        Raw::VecTy(a_r, n_r) => {
            let (ca, ua_v) = infer(arena, ctx, a_r)?;
            let ua = check_universe(ua_v)?;
            let cn = check(arena, ctx, n_r, arena.alloc(Val::VNat))?;
            Ok((arena.alloc(Term::VecTy(ca, cn)), arena.alloc(Val::VUniv(ua))))
        }
        Raw::VNil(a_r) => {
            let (ca, ua_v) = infer(arena, ctx, a_r)?;
            let _ = check_universe(ua_v)?;
            let va = eval(arena, ctx.env, ca);
            Ok((
                arena.alloc(Term::VNil(ca)),
                arena.alloc(Val::VVec(va, arena.alloc(Val::VZero))),
            ))
        }
        Raw::VCons(a_r, n_r, x_r, xs_r) => {
            let (ca, ua_v) = infer(arena, ctx, a_r)?;
            let _ = check_universe(ua_v)?;
            let va = eval(arena, ctx.env, ca);
            let cn = check(arena, ctx, n_r, arena.alloc(Val::VNat))?;
            let vn = eval(arena, ctx.env, cn);
            let cx = check(arena, ctx, x_r, va)?;
            let cxs = check(arena, ctx, xs_r, arena.alloc(Val::VVec(va, vn)))?;
            Ok((
                arena.alloc(Term::VCons(ca, cn, cx, cxs)),
                arena.alloc(Val::VVec(va, arena.alloc(Val::VSucc(vn)))),
            ))
        }
        Raw::VecElim(a_r, p_r, nc_r, cc_r, len_r, v_r) => {
            let (ca, ua_v) = infer(arena, ctx, a_r)?;
            let _ = check_universe(ua_v)?;
            let va = eval(arena, ctx.env, ca);

            // P : Pi (n:Nat). Vec A n -> U
            let p_ty = build_vec_motive_ty(arena, va);
            let cp = check(arena, ctx, p_r, p_ty)?;
            let vp = eval(arena, ctx.env, cp);

            // nil_case : P Zero (VNil A)
            let p0 = vapp(arena, vp, arena.alloc(Val::VZero));
            let nil_ty = vapp(arena, p0, arena.alloc(Val::VVNil(va)));
            let cnc = check(arena, ctx, nc_r, nil_ty)?;

            // cons_case : Pi (n:Nat) (x:A) (xs:Vec A n). P n xs -> P (Succ n) (VCons A n x xs)
            let cons_ty = build_vec_cons_ty(arena, va, vp);
            let ccc = check(arena, ctx, cc_r, cons_ty)?;

            let clen = check(arena, ctx, len_r, arena.alloc(Val::VNat))?;
            let vlen = eval(arena, ctx.env, clen);
            let cv = check(arena, ctx, v_r, arena.alloc(Val::VVec(va, vlen)))?;
            let vv = eval(arena, ctx.env, cv);

            let res_ty = vapp(arena, vapp(arena, vp, vlen), vv);
            Ok((arena.alloc(Term::VecElim(ca, cp, cnc, ccc, clen, cv)), res_ty))
        }
        Raw::Eq(a_r, x_r, y_r) => {
            let (ca, ua_v) = infer(arena, ctx, a_r)?;
            let ua = check_universe(ua_v)?;
            let va = eval(arena, ctx.env, ca);
            let cx = check(arena, ctx, x_r, va)?;
            let cy = check(arena, ctx, y_r, va)?;
            Ok((arena.alloc(Term::Eq(ca, cx, cy)), arena.alloc(Val::VUniv(ua.max(0)))))
        }
        Raw::Refl(a_r, x_r) => {
            let (ca, ua_v) = infer(arena, ctx, a_r)?;
            let _ = check_universe(ua_v)?;
            let va = eval(arena, ctx.env, ca);
            let cx = check(arena, ctx, x_r, va)?;
            let vx = eval(arena, ctx.env, cx);
            Ok((arena.alloc(Term::Refl(ca, cx)), arena.alloc(Val::VEq(va, vx, vx))))
        }
        Raw::J(a_r, p_r, r_r, x_r, y_r, eq_r) => {
            let (ca, ua_v) = infer(arena, ctx, a_r)?;
            let _ = check_universe(ua_v)?;
            let va = eval(arena, ctx.env, ca);
            let p_ty = build_j_motive_ty(arena, va);
            let cp = check(arena, ctx, p_r, p_ty)?;
            let vp = eval(arena, ctx.env, cp);

            let r_ty = build_j_refl_ty(arena, va, vp);
            let cr = check(arena, ctx, r_r, r_ty)?;

            let cx = check(arena, ctx, x_r, va)?;
            let cy = check(arena, ctx, y_r, va)?;
            let vx = eval(arena, ctx.env, cx);
            let vy = eval(arena, ctx.env, cy);
            let ceq = check(arena, ctx, eq_r, arena.alloc(Val::VEq(va, vx, vy)))?;
            let veq = eval(arena, ctx.env, ceq);

            let pxy = vapp(arena, vapp(arena, vp, vx), vy);
            let res_ty = vapp(arena, pxy, veq);
            Ok((arena.alloc(Term::J(ca, cp, cr, cx, cy, ceq)), res_ty))
        }
        Raw::Let(x, ty_r, val_r, body_r) => {
            let (cty, ty_u) = infer(arena, ctx, ty_r)?;
            let _ = check_universe(ty_u)?;
            let vty = eval(arena, ctx.env, cty);
            let cval = check(arena, ctx, val_r, vty)?;
            let vval = eval(arena, ctx.env, cval);
            let next_ctx = ctx.define(arena, *x, vval, vty);
            let (cbody, res_ty) = infer(arena, &next_ctx, body_r)?;
            Ok((arena.alloc(Term::Let(cval, cbody)), res_ty))
        }
        Raw::Ann(term_r, ty_r) => {
            let (cty, ty_u) = infer(arena, ctx, ty_r)?;
            let _ = check_universe(ty_u)?;
            let vty = eval(arena, ctx.env, cty);
            let cterm = check(arena, ctx, term_r, vty)?;
            Ok((cterm, vty))
        }
    }
}

fn build_nat_step_ty<'a>(arena: &'a Bump, vp: &'a Val<'a>) -> &'a Val<'a> {
    // Env has [vp] at Ix(0)
    // Pi (k:Nat). P k -> P (Succ k)
    let env = arena.alloc(Env::Cons(vp, arena.alloc(Env::Nil)));
    let p_ix1 = arena.alloc(Term::Var(Ix(1)));
    let k_ix0 = arena.alloc(Term::Var(Ix(0)));
    let p_ix2 = arena.alloc(Term::Var(Ix(2)));
    let k_ix1 = arena.alloc(Term::Var(Ix(1)));
    let pk = arena.alloc(Term::App(p_ix1, k_ix0));
    let psk = arena.alloc(Term::App(p_ix2, arena.alloc(Term::Succ(k_ix1))));
    let inner_pi = arena.alloc(Term::Pi(pk, psk));
    arena.alloc(Val::VPi(arena.alloc(Val::VNat), Closure { env, body: inner_pi }))
}

fn build_vec_motive_ty<'a>(arena: &'a Bump, va: &'a Val<'a>) -> &'a Val<'a> {
    // Env has [va] at Ix(0)
    // Pi (n:Nat). Vec A n -> U0
    let env = arena.alloc(Env::Cons(va, arena.alloc(Env::Nil)));
    let vec_an = arena.alloc(Term::VecTy(arena.alloc(Term::Var(Ix(1))), arena.alloc(Term::Var(Ix(0)))));
    let inner_pi = arena.alloc(Term::Pi(vec_an, arena.alloc(Term::Univ(0))));
    arena.alloc(Val::VPi(arena.alloc(Val::VNat), Closure { env, body: inner_pi }))
}

fn build_vec_cons_ty<'a>(arena: &'a Bump, va: &'a Val<'a>, vp: &'a Val<'a>) -> &'a Val<'a> {
    // Env: [vp (Ix 1), va (Ix 0)] -> wait: Cons(vp, Cons(va, Nil)) => vp is Ix(0), va is Ix(1)
    // Under n (Ix 0): vp=Ix(1), va=Ix(2)
    // Under x (Ix 0): n=Ix(1), vp=Ix(2), va=Ix(3)
    // Under xs (Ix 0): x=Ix(1), n=Ix(2), vp=Ix(3), va=Ix(4)
    // Under rec (Ix 0): xs=Ix(1), x=Ix(2), n=Ix(3), vp=Ix(4), va=Ix(5)
    let env0 = arena.alloc(Env::Cons(vp, arena.alloc(Env::Cons(va, arena.alloc(Env::Nil)))));
    let rec_ty = arena.alloc(Term::App(
        arena.alloc(Term::App(arena.alloc(Term::Var(Ix(3))), arena.alloc(Term::Var(Ix(2))))),
        arena.alloc(Term::Var(Ix(0))),
    ));
    let succ_n = arena.alloc(Term::Succ(arena.alloc(Term::Var(Ix(3)))));
    let vcons_term = arena.alloc(Term::VCons(
        arena.alloc(Term::Var(Ix(5))),
        arena.alloc(Term::Var(Ix(3))),
        arena.alloc(Term::Var(Ix(2))),
        arena.alloc(Term::Var(Ix(1))),
    ));
    let ret_ty = arena.alloc(Term::App(
        arena.alloc(Term::App(arena.alloc(Term::Var(Ix(4))), succ_n)),
        vcons_term,
    ));
    let pi_rec = arena.alloc(Term::Pi(rec_ty, ret_ty));
    let vec_an = arena.alloc(Term::VecTy(arena.alloc(Term::Var(Ix(3))), arena.alloc(Term::Var(Ix(1)))));
    let pi_xs = arena.alloc(Term::Pi(vec_an, pi_rec));
    let pi_x = arena.alloc(Term::Pi(arena.alloc(Term::Var(Ix(2))), pi_xs));
    arena.alloc(Val::VPi(arena.alloc(Val::VNat), Closure { env: env0, body: pi_x }))
}

fn build_j_motive_ty<'a>(arena: &'a Bump, va: &'a Val<'a>) -> &'a Val<'a> {
    // Env: [va (Ix 0)]
    // Pi (x:A) (y:A). Eq A x y -> U0
    let env = arena.alloc(Env::Cons(va, arena.alloc(Env::Nil)));
    let eq_xy = arena.alloc(Term::Eq(
        arena.alloc(Term::Var(Ix(2))),
        arena.alloc(Term::Var(Ix(1))),
        arena.alloc(Term::Var(Ix(0))),
    ));
    let pi_eq = arena.alloc(Term::Pi(eq_xy, arena.alloc(Term::Univ(0))));
    let pi_y = arena.alloc(Term::Pi(arena.alloc(Term::Var(Ix(1))), pi_eq));
    arena.alloc(Val::VPi(va, Closure { env, body: pi_y }))
}

fn build_j_refl_ty<'a>(arena: &'a Bump, va: &'a Val<'a>, vp: &'a Val<'a>) -> &'a Val<'a> {
    // Env: [vp (Ix 0), va (Ix 1)]
    // Pi (x:A). P x x (Refl A x)
    let env = arena.alloc(Env::Cons(vp, arena.alloc(Env::Cons(va, arena.alloc(Env::Nil)))));
    let refl_x = arena.alloc(Term::Refl(arena.alloc(Term::Var(Ix(2))), arena.alloc(Term::Var(Ix(0)))));
    let body = arena.alloc(Term::App(
        arena.alloc(Term::App(
            arena.alloc(Term::App(arena.alloc(Term::Var(Ix(1))), arena.alloc(Term::Var(Ix(0))))),
            arena.alloc(Term::Var(Ix(0))),
        )),
        refl_x,
    ));
    arena.alloc(Val::VPi(va, Closure { env, body }))
}
