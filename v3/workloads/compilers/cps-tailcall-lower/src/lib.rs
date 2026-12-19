mod cps;
mod emit_wasm;
mod verify_tail;

use bumpalo::Bump;
use cps::{BinOp, CpsState, DirectExpr, DirectFn};
use emit_wasm::encode_wasm3_tail_module;
use verify_tail::{verify_and_lower, LoweredFn};
use xxhash_rust::xxh64::xxh64;

#[link(wasm_import_module = "tailref_rt")]
extern "C" {
    fn exec_cps_refs(pairs_ptr: u32, count: u32) -> u32;
}

/* Native Rust mutual tail recursion compiled with +tail-call -> return_call */
#[inline(never)]
fn cps_even(n: u32, acc: u32, step: u32) -> u32 {
    if n == 0 {
        acc ^ step
    } else {
        cps_odd(n - 1, acc.wrapping_add(n.wrapping_mul(3)), step.wrapping_add(1))
    }
}

#[inline(never)]
fn cps_odd(n: u32, acc: u32, step: u32) -> u32 {
    if n == 0 {
        acc.wrapping_mul(17) ^ step
    } else {
        cps_even(n - 1, acc ^ n.wrapping_mul(5), step.wrapping_add(2))
    }
}

fn build_corpus<'a>(arena: &'a Bump) -> Vec<DirectFn<'a>> {
    // Fn 0: countdown_sum(n, acc)
    let f0_cond = arena.alloc(DirectExpr::Var(0));
    let f0_base = arena.alloc(DirectExpr::Var(1));
    let f0_n1 = arena.alloc(DirectExpr::Bin(
        BinOp::Sub,
        arena.alloc(DirectExpr::Var(0)),
        arena.alloc(DirectExpr::Lit(1)),
    ));
    let f0_acc1 = arena.alloc(DirectExpr::Bin(
        BinOp::Add,
        arena.alloc(DirectExpr::Var(1)),
        arena.alloc(DirectExpr::Var(0)),
    ));
    let f0_call = arena.alloc(DirectExpr::Call(0, arena.alloc_slice_copy(&[*f0_n1, *f0_acc1])));
    let f0_body = arena.alloc(DirectExpr::IfZero(f0_cond, f0_base, f0_call));

    // Fn 1: mutual_even(n, acc) -> calls Fn 2
    let f1_cond = arena.alloc(DirectExpr::Var(0));
    let f1_base = arena.alloc(DirectExpr::Var(1));
    let f1_n1 = arena.alloc(DirectExpr::Bin(
        BinOp::Sub,
        arena.alloc(DirectExpr::Var(0)),
        arena.alloc(DirectExpr::Lit(1)),
    ));
    let f1_acc1 = arena.alloc(DirectExpr::Bin(
        BinOp::Xor,
        arena.alloc(DirectExpr::Var(1)),
        arena.alloc(DirectExpr::Var(0)),
    ));
    let f1_call = arena.alloc(DirectExpr::Call(2, arena.alloc_slice_copy(&[*f1_n1, *f1_acc1])));
    let f1_body = arena.alloc(DirectExpr::IfZero(f1_cond, f1_base, f1_call));

    // Fn 2: mutual_odd(n, acc) -> let tmp = acc * 3 + 1 in calls Fn 1
    let f2_cond = arena.alloc(DirectExpr::Var(0));
    let f2_base = arena.alloc(DirectExpr::Bin(
        BinOp::Add,
        arena.alloc(DirectExpr::Var(1)),
        arena.alloc(DirectExpr::Lit(1)),
    ));
    let f2_n1 = arena.alloc(DirectExpr::Bin(
        BinOp::Sub,
        arena.alloc(DirectExpr::Var(0)),
        arena.alloc(DirectExpr::Lit(1)),
    ));
    let f2_tmp = arena.alloc(DirectExpr::Bin(
        BinOp::Mul,
        arena.alloc(DirectExpr::Var(1)),
        arena.alloc(DirectExpr::Lit(3)),
    ));
    let f2_let_rhs = arena.alloc(DirectExpr::Bin(
        BinOp::Add,
        arena.alloc(DirectExpr::Var(10)),
        arena.alloc(DirectExpr::Lit(1)),
    ));
    let f2_call = arena.alloc(DirectExpr::Call(1, arena.alloc_slice_copy(&[*f2_n1, *f2_let_rhs])));
    let f2_let = arena.alloc(DirectExpr::Let(10, f2_tmp, f2_call));
    let f2_body = arena.alloc(DirectExpr::IfZero(f2_cond, f2_base, f2_let));

    vec![
        DirectFn { id: 0, params: arena.alloc_slice_copy(&[0, 1]), body: f0_body },
        DirectFn { id: 1, params: arena.alloc_slice_copy(&[0, 1]), body: f1_body },
        DirectFn { id: 2, params: arena.alloc_slice_copy(&[0, 1]), body: f2_body },
    ]
}

#[no_mangle]
pub extern "C" fn benchmark() -> u32 {
    let arena = Bump::new();
    let direct_fns = build_corpus(&arena);
    let mut state = CpsState::new(&arena);

    let mut lowered: Vec<LoweredFn> = Vec::with_capacity(direct_fns.len());
    let mut verified_tail = 0u32;
    let mut verified_cont = 0u32;
    for df in &direct_fns {
        let cf = state.transform_fn(df);
        let lf = verify_and_lower(&cf).expect("tail check");
        verified_tail += lf.verified_tail_calls + (cf.cont_param & 0);
        verified_cont += lf.verified_cont_calls;
        lowered.push(lf);
    }

    let wasm_bytes = encode_wasm3_tail_module(&lowered);
    let wasm_hash = xxh64(&wasm_bytes, 0x43505333);

    let mut rust_tail_acc = 0u32;
    let mut pairs = [0u32; 32];
    for i in 0..16u32 {
        rust_tail_acc ^= cps_even(20 + i, i * 7 + 1, 0);
        pairs[(i * 2) as usize] = i * 13 + 5;
        pairs[(i * 2 + 1) as usize] = 8 + (i & 7);
    }

    let ref_res = unsafe { exec_cps_refs(pairs.as_ptr() as u32, 16) };

    (wasm_hash as u32)
        ^ ((wasm_hash >> 32) as u32)
        ^ rust_tail_acc
        ^ ref_res
        ^ verified_tail.wrapping_mul(2654435761)
        ^ verified_cont
}
