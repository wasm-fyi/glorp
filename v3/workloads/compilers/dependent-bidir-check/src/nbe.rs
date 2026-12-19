use crate::domain::{Closure, Elim, Env, Spine, Val};
use crate::syntax::{Ix, Lvl, Term};
use bumpalo::Bump;

pub fn vvar<'a>(arena: &'a Bump, lvl: Lvl) -> &'a Val<'a> {
    arena.alloc(Val::VNeutral(lvl, arena.alloc(Spine::Nil)))
}

pub fn apply_clos<'a>(arena: &'a Bump, c: Closure<'a>, arg: &'a Val<'a>) -> &'a Val<'a> {
    let ext = arena.alloc(Env::Cons(arg, c.env));
    eval(arena, ext, c.body)
}

pub fn vapp<'a>(arena: &'a Bump, f: &'a Val<'a>, a: &'a Val<'a>) -> &'a Val<'a> {
    match f {
        Val::VLam(c) => apply_clos(arena, *c, a),
        Val::VNeutral(h, sp) => arena.alloc(Val::VNeutral(*h, arena.alloc(Spine::Snoc(sp, Elim::App(a))))),
        _ => panic!("ill-typed vapp"),
    }
}

pub fn vfst<'a>(arena: &'a Bump, v: &'a Val<'a>) -> &'a Val<'a> {
    match v {
        Val::VPair(a, _) => a,
        Val::VNeutral(h, sp) => arena.alloc(Val::VNeutral(*h, arena.alloc(Spine::Snoc(sp, Elim::Fst)))),
        _ => panic!("ill-typed vfst"),
    }
}

pub fn vsnd<'a>(arena: &'a Bump, v: &'a Val<'a>) -> &'a Val<'a> {
    match v {
        Val::VPair(_, b) => b,
        Val::VNeutral(h, sp) => arena.alloc(Val::VNeutral(*h, arena.alloc(Spine::Snoc(sp, Elim::Snd)))),
        _ => panic!("ill-typed vsnd"),
    }
}

pub fn vnat_elim<'a>(
    arena: &'a Bump,
    p: &'a Val<'a>,
    z: &'a Val<'a>,
    s: &'a Val<'a>,
    n: &'a Val<'a>,
) -> &'a Val<'a> {
    match n {
        Val::VZero => z,
        Val::VSucc(k) => {
            let rec = vnat_elim(arena, p, z, s, k);
            let step_k = vapp(arena, s, k);
            vapp(arena, step_k, rec)
        }
        Val::VNeutral(h, sp) => arena.alloc(Val::VNeutral(
            *h,
            arena.alloc(Spine::Snoc(sp, Elim::NatElim(p, z, s))),
        )),
        _ => panic!("ill-typed natElim"),
    }
}

pub fn vvec_elim<'a>(
    arena: &'a Bump,
    a: &'a Val<'a>,
    p: &'a Val<'a>,
    nil_case: &'a Val<'a>,
    cons_case: &'a Val<'a>,
    len: &'a Val<'a>,
    vec: &'a Val<'a>,
) -> &'a Val<'a> {
    match vec {
        Val::VVNil(_) => nil_case,
        Val::VVCons(_, n, hd, tl) => {
            let rec = vvec_elim(arena, a, p, nil_case, cons_case, n, tl);
            let f1 = vapp(arena, cons_case, n);
            let f2 = vapp(arena, f1, hd);
            let f3 = vapp(arena, f2, tl);
            vapp(arena, f3, rec)
        }
        Val::VNeutral(h, sp) => arena.alloc(Val::VNeutral(
            *h,
            arena.alloc(Spine::Snoc(sp, Elim::VecElim(a, p, nil_case, cons_case, len))),
        )),
        _ => panic!("ill-typed vecElim"),
    }
}

pub fn vj_elim<'a>(
    arena: &'a Bump,
    a: &'a Val<'a>,
    p: &'a Val<'a>,
    r: &'a Val<'a>,
    x: &'a Val<'a>,
    y: &'a Val<'a>,
    eq_v: &'a Val<'a>,
) -> &'a Val<'a> {
    match eq_v {
        Val::VRefl(_, _) => vapp(arena, r, x),
        Val::VNeutral(h, sp) => arena.alloc(Val::VNeutral(
            *h,
            arena.alloc(Spine::Snoc(sp, Elim::JElim(a, p, r, x, y))),
        )),
        _ => panic!("ill-typed J"),
    }
}

pub fn eval<'a>(arena: &'a Bump, env: &'a Env<'a>, term: &'a Term<'a>) -> &'a Val<'a> {
    match term {
        Term::Var(ix) => env.lookup(ix.0),
        Term::Univ(l) => arena.alloc(Val::VUniv(*l)),
        Term::Pi(a, b) => {
            let va = eval(arena, env, a);
            arena.alloc(Val::VPi(va, Closure { env, body: b }))
        }
        Term::Lam(body) => arena.alloc(Val::VLam(Closure { env, body })),
        Term::App(f, a) => {
            let vf = eval(arena, env, f);
            let va = eval(arena, env, a);
            vapp(arena, vf, va)
        }
        Term::Sigma(a, b) => {
            let va = eval(arena, env, a);
            arena.alloc(Val::VSigma(va, Closure { env, body: b }))
        }
        Term::Pair(a, b) => arena.alloc(Val::VPair(eval(arena, env, a), eval(arena, env, b))),
        Term::Fst(p) => vfst(arena, eval(arena, env, p)),
        Term::Snd(p) => vsnd(arena, eval(arena, env, p)),
        Term::Nat => arena.alloc(Val::VNat),
        Term::Zero => arena.alloc(Val::VZero),
        Term::Succ(k) => arena.alloc(Val::VSucc(eval(arena, env, k))),
        Term::NatElim(p, z, s, n) => {
            let vp = eval(arena, env, p);
            let vz = eval(arena, env, z);
            let vs = eval(arena, env, s);
            let vn = eval(arena, env, n);
            vnat_elim(arena, vp, vz, vs, vn)
        }
        Term::VecTy(a, n) => arena.alloc(Val::VVec(eval(arena, env, a), eval(arena, env, n))),
        Term::VNil(a) => arena.alloc(Val::VVNil(eval(arena, env, a))),
        Term::VCons(a, n, x, xs) => arena.alloc(Val::VVCons(
            eval(arena, env, a),
            eval(arena, env, n),
            eval(arena, env, x),
            eval(arena, env, xs),
        )),
        Term::VecElim(a, p, nc, cc, len, v) => vvec_elim(
            arena,
            eval(arena, env, a),
            eval(arena, env, p),
            eval(arena, env, nc),
            eval(arena, env, cc),
            eval(arena, env, len),
            eval(arena, env, v),
        ),
        Term::Eq(a, x, y) => arena.alloc(Val::VEq(eval(arena, env, a), eval(arena, env, x), eval(arena, env, y))),
        Term::Refl(a, x) => arena.alloc(Val::VRefl(eval(arena, env, a), eval(arena, env, x))),
        Term::J(a, p, r, x, y, eq) => vj_elim(
            arena,
            eval(arena, env, a),
            eval(arena, env, p),
            eval(arena, env, r),
            eval(arena, env, x),
            eval(arena, env, y),
            eval(arena, env, eq),
        ),
        Term::Let(val_t, body) => {
            let v = eval(arena, env, val_t);
            let ext = arena.alloc(Env::Cons(v, env));
            eval(arena, ext, body)
        }
    }
}

fn quote_spine<'a>(arena: &'a Bump, lvl: Lvl, h: Lvl, sp: &'a Spine<'a>) -> &'a Term<'a> {
    match sp {
        Spine::Nil => {
            let ix = lvl.0 - h.0 - 1;
            arena.alloc(Term::Var(Ix(ix)))
        }
        Spine::Snoc(rest, elim) => {
            let head_t = quote_spine(arena, lvl, h, rest);
            match elim {
                Elim::App(arg) => arena.alloc(Term::App(head_t, quote(arena, lvl, arg))),
                Elim::Fst => arena.alloc(Term::Fst(head_t)),
                Elim::Snd => arena.alloc(Term::Snd(head_t)),
                Elim::NatElim(p, z, s) => arena.alloc(Term::NatElim(
                    quote(arena, lvl, p),
                    quote(arena, lvl, z),
                    quote(arena, lvl, s),
                    head_t,
                )),
                Elim::VecElim(a, p, nc, cc, len) => arena.alloc(Term::VecElim(
                    quote(arena, lvl, a),
                    quote(arena, lvl, p),
                    quote(arena, lvl, nc),
                    quote(arena, lvl, cc),
                    quote(arena, lvl, len),
                    head_t,
                )),
                Elim::JElim(a, p, r, x, y) => arena.alloc(Term::J(
                    quote(arena, lvl, a),
                    quote(arena, lvl, p),
                    quote(arena, lvl, r),
                    quote(arena, lvl, x),
                    quote(arena, lvl, y),
                    head_t,
                )),
            }
        }
    }
}

pub fn quote<'a>(arena: &'a Bump, lvl: Lvl, val: &'a Val<'a>) -> &'a Term<'a> {
    match val {
        Val::VUniv(u) => arena.alloc(Term::Univ(*u)),
        Val::VPi(a, c) => {
            let qa = quote(arena, lvl, a);
            let qb = quote(arena, Lvl(lvl.0 + 1), apply_clos(arena, *c, vvar(arena, lvl)));
            arena.alloc(Term::Pi(qa, qb))
        }
        Val::VLam(c) => {
            let qb = quote(arena, Lvl(lvl.0 + 1), apply_clos(arena, *c, vvar(arena, lvl)));
            arena.alloc(Term::Lam(qb))
        }
        Val::VSigma(a, c) => {
            let qa = quote(arena, lvl, a);
            let qb = quote(arena, Lvl(lvl.0 + 1), apply_clos(arena, *c, vvar(arena, lvl)));
            arena.alloc(Term::Sigma(qa, qb))
        }
        Val::VPair(a, b) => arena.alloc(Term::Pair(quote(arena, lvl, a), quote(arena, lvl, b))),
        Val::VNat => arena.alloc(Term::Nat),
        Val::VZero => arena.alloc(Term::Zero),
        Val::VSucc(k) => arena.alloc(Term::Succ(quote(arena, lvl, k))),
        Val::VVec(a, n) => arena.alloc(Term::VecTy(quote(arena, lvl, a), quote(arena, lvl, n))),
        Val::VVNil(a) => arena.alloc(Term::VNil(quote(arena, lvl, a))),
        Val::VVCons(a, n, x, xs) => arena.alloc(Term::VCons(
            quote(arena, lvl, a),
            quote(arena, lvl, n),
            quote(arena, lvl, x),
            quote(arena, lvl, xs),
        )),
        Val::VEq(a, x, y) => arena.alloc(Term::Eq(
            quote(arena, lvl, a),
            quote(arena, lvl, x),
            quote(arena, lvl, y),
        )),
        Val::VRefl(a, x) => arena.alloc(Term::Refl(quote(arena, lvl, a), quote(arena, lvl, x))),
        Val::VNeutral(h, sp) => quote_spine(arena, lvl, *h, sp),
    }
}

fn conv_spine<'a>(arena: &'a Bump, lvl: Lvl, s1: &'a Spine<'a>, s2: &'a Spine<'a>) -> bool {
    match (s1, s2) {
        (Spine::Nil, Spine::Nil) => true,
        (Spine::Snoc(r1, e1), Spine::Snoc(r2, e2)) => {
            if !conv_spine(arena, lvl, r1, r2) {
                return false;
            }
            match (e1, e2) {
                (Elim::App(a1), Elim::App(a2)) => conv(arena, lvl, a1, a2),
                (Elim::Fst, Elim::Fst) | (Elim::Snd, Elim::Snd) => true,
                (Elim::NatElim(p1, z1, s1e), Elim::NatElim(p2, z2, s2e)) => {
                    conv(arena, lvl, p1, p2) && conv(arena, lvl, z1, z2) && conv(arena, lvl, s1e, s2e)
                }
                (Elim::VecElim(a1, p1, n1, c1, l1), Elim::VecElim(a2, p2, n2, c2, l2)) => {
                    conv(arena, lvl, a1, a2)
                        && conv(arena, lvl, p1, p2)
                        && conv(arena, lvl, n1, n2)
                        && conv(arena, lvl, c1, c2)
                        && conv(arena, lvl, l1, l2)
                }
                (Elim::JElim(a1, p1, r1e, x1, y1), Elim::JElim(a2, p2, r2e, x2, y2)) => {
                    conv(arena, lvl, a1, a2)
                        && conv(arena, lvl, p1, p2)
                        && conv(arena, lvl, r1e, r2e)
                        && conv(arena, lvl, x1, x2)
                        && conv(arena, lvl, y1, y2)
                }
                _ => false,
            }
        }
        _ => false,
    }
}

pub fn conv<'a>(arena: &'a Bump, lvl: Lvl, v1: &'a Val<'a>, v2: &'a Val<'a>) -> bool {
    match (v1, v2) {
        (Val::VUniv(a), Val::VUniv(b)) => a == b,
        (Val::VPi(a1, c1), Val::VPi(a2, c2)) | (Val::VSigma(a1, c1), Val::VSigma(a2, c2)) => {
            if !conv(arena, lvl, a1, a2) {
                return false;
            }
            let x = vvar(arena, lvl);
            conv(arena, Lvl(lvl.0 + 1), apply_clos(arena, *c1, x), apply_clos(arena, *c2, x))
        }
        (Val::VLam(c1), Val::VLam(c2)) => {
            let x = vvar(arena, lvl);
            conv(arena, Lvl(lvl.0 + 1), apply_clos(arena, *c1, x), apply_clos(arena, *c2, x))
        }
        /* Function eta-equivalence */
        (Val::VLam(c), other) | (other, Val::VLam(c)) => {
            let x = vvar(arena, lvl);
            conv(arena, Lvl(lvl.0 + 1), apply_clos(arena, *c, x), vapp(arena, other, x))
        }
        (Val::VPair(a1, b1), Val::VPair(a2, b2)) => {
            conv(arena, lvl, a1, a2) && conv(arena, lvl, b1, b2)
        }
        /* Pair eta-equivalence */
        (Val::VPair(a, b), other) | (other, Val::VPair(a, b)) => {
            conv(arena, lvl, a, vfst(arena, other)) && conv(arena, lvl, b, vsnd(arena, other))
        }
        (Val::VNat, Val::VNat) | (Val::VZero, Val::VZero) => true,
        (Val::VSucc(a), Val::VSucc(b)) => conv(arena, lvl, a, b),
        (Val::VVec(a1, n1), Val::VVec(a2, n2)) => {
            conv(arena, lvl, a1, a2) && conv(arena, lvl, n1, n2)
        }
        (Val::VVNil(a1), Val::VVNil(a2)) => conv(arena, lvl, a1, a2),
        (Val::VVCons(a1, n1, x1, xs1), Val::VVCons(a2, n2, x2, xs2)) => {
            conv(arena, lvl, a1, a2)
                && conv(arena, lvl, n1, n2)
                && conv(arena, lvl, x1, x2)
                && conv(arena, lvl, xs1, xs2)
        }
        (Val::VEq(a1, x1, y1), Val::VEq(a2, x2, y2)) => {
            conv(arena, lvl, a1, a2) && conv(arena, lvl, x1, x2) && conv(arena, lvl, y1, y2)
        }
        (Val::VRefl(a1, x1), Val::VRefl(a2, x2)) => {
            conv(arena, lvl, a1, a2) && conv(arena, lvl, x1, x2)
        }
        (Val::VNeutral(h1, sp1), Val::VNeutral(h2, sp2)) => {
            h1.0 == h2.0 && conv_spine(arena, lvl, sp1, sp2)
        }
        _ => false,
    }
}
