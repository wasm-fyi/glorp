mod check;
mod domain;
mod emit_gc;
mod nbe;
mod syntax;

use bumpalo::Bump;
use check::{check as bidir_check, infer, Ctx};
use emit_gc::encode_wasmgc_nbe_types;
use nbe::{conv, eval, quote};
use syntax::{Name, Raw, Term};
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "gc_nbe")]
extern "C" {
    fn eval_nbe_domain(terms_ptr: u32, count: u32) -> u32;
}

#[no_mangle]
pub extern "C" fn benchmark() -> u32 {
    let arena = Bump::new();
    let ctx = Ctx::empty(&arena);

    let n_a = Name(1);
    let _n_b = Name(2);
    let n_x = Name(3);
    let n_y = Name(4);
    let n_f = Name(5);
    let n_n = Name(6);
    let n_m = Name(7);
    let n_k = Name(8);
    let n_r = Name(9);
    let n_v = Name(10);

    // 1. Polymorphic dependent identity: Pi (A:U0). A -> A
    let id_ty = arena.alloc(Raw::Pi(
        n_a,
        arena.alloc(Raw::Univ(0)),
        arena.alloc(Raw::Pi(n_x, arena.alloc(Raw::Var(n_a)), arena.alloc(Raw::Var(n_a)))),
    ));
    let id_term = arena.alloc(Raw::Ann(
        arena.alloc(Raw::Lam(n_a, arena.alloc(Raw::Lam(n_x, arena.alloc(Raw::Var(n_x)))))),
        id_ty,
    ));
    let (c_id, v_id_ty) = infer(&arena, &ctx, id_term).expect("id typecheck");

    // 2. Nat addition via NatElim: add : Nat -> Nat -> Nat
    // add = \n. \m. NatElim (\_. Nat) m (\k. \r. Succ r) n
    let nat_r = arena.alloc(Raw::Nat);
    let add_ty = arena.alloc(Raw::Pi(
        n_n,
        nat_r,
        arena.alloc(Raw::Pi(n_m, nat_r, nat_r)),
    ));
    let add_p = arena.alloc(Raw::Lam(n_k, nat_r));
    let add_s = arena.alloc(Raw::Lam(
        n_k,
        arena.alloc(Raw::Lam(n_r, arena.alloc(Raw::Succ(arena.alloc(Raw::Var(n_r)))))),
    ));
    let add_body = arena.alloc(Raw::Lam(
        n_n,
        arena.alloc(Raw::Lam(
            n_m,
            arena.alloc(Raw::NatElim(add_p, arena.alloc(Raw::Var(n_m)), add_s, arena.alloc(Raw::Var(n_n)))),
        )),
    ));
    let add_raw = arena.alloc(Raw::Ann(add_body, add_ty));
    let (c_add, _) = infer(&arena, &ctx, add_raw).expect("add typecheck");

    // 3. Proof by NbE reduction via Raw::Let that add 2 3 == 5 (Eq Nat (add 2 3) 5)
    let two = arena.alloc(Raw::Succ(arena.alloc(Raw::Succ(arena.alloc(Raw::Zero)))));
    let three = arena.alloc(Raw::Succ(two));
    let five = arena.alloc(Raw::Succ(arena.alloc(Raw::Succ(three))));
    let add_2_3 = arena.alloc(Raw::Let(
        n_f,
        add_ty,
        add_body,
        arena.alloc(Raw::App(arena.alloc(Raw::App(arena.alloc(Raw::Var(n_f)), two)), three)),
    ));
    let eq_ty = arena.alloc(Raw::Eq(nat_r, add_2_3, five));
    let (c_eq_ty, _) = infer(&arena, &ctx, eq_ty).expect("eq type");
    let v_eq_ty = eval(&arena, ctx.env, c_eq_ty);
    let c_refl = bidir_check(&arena, &ctx, arena.alloc(Raw::Refl(nat_r, five)), v_eq_ty)
        .expect("add 2 3 == 5 by NbE");

    // 4. Inductive length-indexed Vector append via VecElim
    // vec_append : Pi (A:U0) (n:Nat) (m:Nat). Vec A n -> Vec A m -> Vec A (add n m)
    let va = arena.alloc(Raw::Var(n_a));
    let vn = arena.alloc(Raw::Var(n_n));
    let vm = arena.alloc(Raw::Var(n_m));
    let add_nm = arena.alloc(Raw::App(arena.alloc(Raw::App(add_raw, vn)), vm));
    let append_ty = arena.alloc(Raw::Pi(
        n_a,
        arena.alloc(Raw::Univ(0)),
        arena.alloc(Raw::Pi(
            n_n,
            nat_r,
            arena.alloc(Raw::Pi(
                n_m,
                nat_r,
                arena.alloc(Raw::Pi(
                    n_v,
                    arena.alloc(Raw::VecTy(va, vn)),
                    arena.alloc(Raw::Pi(
                        n_y,
                        arena.alloc(Raw::VecTy(va, vm)),
                        arena.alloc(Raw::VecTy(va, add_nm)),
                    )),
                )),
            )),
        )),
    ));
    let motive = arena.alloc(Raw::Lam(
        n_k,
        arena.alloc(Raw::Lam(
            n_f,
            arena.alloc(Raw::Pi(
                n_y,
                arena.alloc(Raw::VecTy(va, vm)),
                arena.alloc(Raw::VecTy(
                    va,
                    arena.alloc(Raw::App(arena.alloc(Raw::App(add_raw, arena.alloc(Raw::Var(n_k)))), vm)),
                )),
            )),
        )),
    ));
    let nil_case = arena.alloc(Raw::Lam(n_y, arena.alloc(Raw::Var(n_y))));
    let cons_case = arena.alloc(Raw::Lam(
        n_k,
        arena.alloc(Raw::Lam(
            n_x,
            arena.alloc(Raw::Lam(
                n_f,
                arena.alloc(Raw::Lam(
                    n_r,
                    arena.alloc(Raw::Lam(
                        n_y,
                        arena.alloc(Raw::VCons(
                            va,
                            arena.alloc(Raw::App(arena.alloc(Raw::App(add_raw, arena.alloc(Raw::Var(n_k)))), vm)),
                            arena.alloc(Raw::Var(n_x)),
                            arena.alloc(Raw::App(arena.alloc(Raw::Var(n_r)), arena.alloc(Raw::Var(n_y)))),
                        )),
                    )),
                )),
            )),
        )),
    ));
    let append_impl = arena.alloc(Raw::Lam(
        n_a,
        arena.alloc(Raw::Lam(
            n_n,
            arena.alloc(Raw::Lam(
                n_m,
                arena.alloc(Raw::Lam(
                    n_v,
                    arena.alloc(Raw::VecElim(va, motive, nil_case, cons_case, vn, arena.alloc(Raw::Var(n_v)))),
                )),
            )),
        )),
    ));
    let (c_append, v_append_ty) = infer(&arena, &ctx, arena.alloc(Raw::Ann(append_impl, append_ty)))
        .expect("vec_append typecheck");

    // 5. Evaluate append on concrete length-2 and length-1 Nat vectors and check type Vec Nat 3
    let v_len1 = arena.alloc(Raw::VCons(nat_r, arena.alloc(Raw::Zero), five, arena.alloc(Raw::VNil(nat_r))));
    let v_len2 = arena.alloc(Raw::VCons(
        nat_r,
        arena.alloc(Raw::Succ(arena.alloc(Raw::Zero))),
        three,
        v_len1,
    ));
    let appended = arena.alloc(Raw::App(
        arena.alloc(Raw::App(
            arena.alloc(Raw::App(
                arena.alloc(Raw::App(
                    arena.alloc(Raw::App(arena.alloc(Raw::Ann(append_impl, append_ty)), nat_r)),
                    two,
                )),
                arena.alloc(Raw::Succ(arena.alloc(Raw::Zero))),
            )),
            v_len2,
        )),
        v_len1,
    ));
    let (c_appended, v_appended_ty) = infer(&arena, &ctx, appended).expect("appended infer");
    let v_expected_3 = eval(
        &arena,
        ctx.env,
        infer(&arena, &ctx, arena.alloc(Raw::VecTy(nat_r, three))).expect("vec 3").0,
    );
    assert!(conv(&arena, ctx.lvl, v_appended_ty, v_expected_3));

    // 6. Negative check: Vec Nat 2 must NOT unify with Vec Nat 3
    let v_expected_2 = eval(
        &arena,
        ctx.env,
        infer(&arena, &ctx, arena.alloc(Raw::VecTy(nat_r, two))).expect("vec 2").0,
    );
    let rejected = !conv(&arena, ctx.lvl, v_appended_ty, v_expected_2);

    // 7. Dependent Sigma pair & J eliminator check
    let sig_ty = arena.alloc(Raw::Sigma(
        n_n,
        nat_r,
        arena.alloc(Raw::VecTy(nat_r, arena.alloc(Raw::Var(n_n)))),
    ));
    let sig_val = arena.alloc(Raw::Ann(arena.alloc(Raw::Pair(three, appended)), sig_ty));
    let (c_sig, _) = infer(&arena, &ctx, sig_val).expect("sigma");
    let (c_snd, _) = infer(&arena, &ctx, arena.alloc(Raw::Snd(sig_val))).expect("snd");
    let (c_fst, _) = infer(&arena, &ctx, arena.alloc(Raw::Fst(sig_val))).expect("fst");

    let j_motive = arena.alloc(Raw::Lam(
        n_x,
        arena.alloc(Raw::Lam(
            n_y,
            arena.alloc(Raw::Lam(n_r, nat_r)),
        )),
    ));
    let j_term = arena.alloc(Raw::J(
        nat_r,
        j_motive,
        arena.alloc(Raw::Lam(n_x, arena.alloc(Raw::Var(n_x)))),
        add_2_3,
        five,
        arena.alloc(Raw::Refl(nat_r, five)),
    ));
    let (c_j, _) = infer(&arena, &ctx, j_term).expect("J elim");

    let q_appended = quote(&arena, ctx.lvl, eval(&arena, ctx.env, c_appended));
    let q_id_ty = quote(&arena, ctx.lvl, v_id_ty);
    let q_app_ty = quote(&arena, ctx.lvl, v_append_ty);

    let core_terms: [&Term<'_>; 10] = [
        c_id, c_add, c_refl, c_append, q_appended, c_sig, c_snd, c_fst, c_j, q_app_ty,
    ];
    let gc_bytes = encode_wasmgc_nbe_types(&core_terms);
    let enc_hash = xxh64(&gc_bytes, 0x4E624533);

    // Invoke live WasmGC NbE domain runtime
    let mut pairs = [0u32; 32];
    for i in 0..16u32 {
        pairs[(i * 2) as usize] = i + 2;
        pairs[(i * 2 + 1) as usize] = i * 3 + 5;
    }
    let gc_dom_hash = unsafe { eval_nbe_domain(pairs.as_ptr() as u32, 16) };

    let extra_tag = match q_id_ty {
        Term::Pi(_, _) => 0x1357u32,
        _ => 0u32,
    };

    (enc_hash as u32)
        ^ ((enc_hash >> 32) as u32)
        ^ gc_dom_hash
        ^ extra_tag
        ^ (if rejected { 0x9e3779b9 } else { 0 })
}
