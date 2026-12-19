#![no_std]

extern crate alloc;

mod alloc_bump;
mod corpus;
mod types;
mod validator;

use alloc::vec::Vec;
use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use corpus::WasmModBuilder;
use types::ValidationError;
use validator::{validate_wasm_mvp, validate_with_wasmparser};
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

#[inline]
fn next_rand(rng: &mut u64) -> u64 {
    *rng = rng.wrapping_add(0x9e3779b97f4a7c15);
    let mut z = *rng;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58476d1ce4e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d049bb133111eb);
    z ^ (z >> 31)
}

fn check_case(
    bytes: &[u8],
    expect_ok: bool,
    expect_err: Option<ValidationError>,
    hasher: &mut Xxh64,
) -> bool {
    let self_res = validate_wasm_mvp(bytes);
    let wp_ok = validate_with_wasmparser(bytes);
    if self_res.is_ok() != expect_ok || wp_ok != expect_ok {
        return false;
    }
    match self_res {
        Ok(stats) => {
            hasher.update(&stats.checked_funcs.to_le_bytes());
            hasher.update(&stats.checked_ops.to_le_bytes());
            hasher.update(&stats.max_opd_depth.to_le_bytes());
            hasher.update(&stats.max_ctrl_depth.to_le_bytes());
            hasher.update(&stats.polymorphic_pops.to_le_bytes());
            hasher.update(&stats.branch_checks.to_le_bytes());
            true
        }
        Err(e) => {
            if let Some(exp) = expect_err {
                if e != exp {
                    return false;
                }
            }
            hasher.update(&[e as u8]);
            true
        }
    }
}

fn verify_kat_suite(hasher: &mut Xxh64) -> u64 {
    // 1. Valid polymorphic stack after unreachable + select + drop + i32.add
    //    unreachable; drop; select; i32.const 7; i32.add; end
    let m1 = WasmModBuilder::build_single_func_module(
        &[],
        &[0x7f],
        &[],
        &[0x00, 0x1a, 0x1b, 0x41, 0x07, 0x6a, 0x0b],
        false,
        false,
        None,
    );
    if !check_case(&m1, true, None, hasher) {
        return 0xDEAD_0010;
    }

    // 2. Valid nested block/loop/br_table with polymorphic restoration in unreachable branch
    //    block (result i32):
    //      loop (void):
    //        local.get 0; br_table 1 [1, 0] -> target 0 (loop, void), target 1 (block, i32?!)
    //    Wait: br_table targets MUST have same arity! So nest two void blocks or two i32 blocks:
    //    block (result i32): block (result i32): i32.const 10; local.get 0; br_table 1 [0, 1]; end; end; end
    let m2 = WasmModBuilder::build_single_func_module(
        &[0x7f],
        &[0x7f],
        &[],
        &[
            0x02, 0x7f, // block i32
            0x02, 0x7f, // block i32
            0x41, 0x0a, // i32.const 10
            0x20, 0x00, // local.get 0
            0x0e, 0x01, 0x00, 0x01, // br_table [0, 1]
            0x0b, // end inner
            0x0b, // end outer
            0x0b, // end func
        ],
        false,
        false,
        None,
    );
    if !check_case(&m2, true, None, hasher) {
        return 0xDEAD_0011;
    }

    // 3. Valid unreachable followed by mismatched concrete push -> MUST FAIL!
    //    unreachable; i64.const 1; i32.eqz; end -> TypeMismatch (i64 != i32)
    let m3 = WasmModBuilder::build_single_func_module(
        &[],
        &[0x7f],
        &[],
        &[0x00, 0x42, 0x01, 0x45, 0x0b],
        false,
        false,
        None,
    );
    if !check_case(&m3, false, Some(ValidationError::TypeMismatch), hasher) {
        return 0xDEAD_0012;
    }

    // 4. Invalid br_table with mismatched target arities (block i32 vs loop void) -> BranchArityMismatch
    let m4 = WasmModBuilder::build_single_func_module(
        &[0x7f],
        &[0x7f],
        &[],
        &[
            0x02, 0x7f, // block i32 (depth 1)
            0x03, 0x40, // loop void (depth 0)
            0x41, 0x01,
            0x20, 0x00,
            0x0e, 0x01, 0x00, 0x01,
            0x0b,
            0x41, 0x00,
            0x0b,
            0x0b,
        ],
        false,
        false,
        None,
    );
    if !check_case(&m4, false, Some(ValidationError::BranchArityMismatch), hasher) {
        return 0xDEAD_0013;
    }

    // 5. Invalid `if (result i32)` without `else` -> InvalidIfElse
    let m5 = WasmModBuilder::build_single_func_module(
        &[0x7f],
        &[0x7f],
        &[],
        &[0x20, 0x00, 0x04, 0x7f, 0x41, 0x05, 0x0b, 0x0b],
        false,
        false,
        None,
    );
    if !check_case(&m5, false, Some(ValidationError::InvalidIfElse), hasher) {
        return 0xDEAD_0014;
    }

    // 6. Valid `if (result i32)` with `else` + `select` + memory load/store + global.set
    let m6 = WasmModBuilder::build_single_func_module(
        &[0x7f],
        &[0x7f],
        &[(1, 0x7e)],
        &[
            0x20, 0x00, // local.get 0
            0x04, 0x7f, // if i32
              0x41, 0x00,
              0x28, 0x02, 0x00, // i32.load align=2 offset=0
            0x05, // else
              0x41, 0x2a,
            0x0b, // end if
            0x24, 0x00, // global.set 0
            0x23, 0x00, // global.get 0
            0x41, 0x01,
            0x20, 0x00,
            0x1b, // select
            0x0b,
        ],
        true,
        false,
        Some(true),
    );
    if !check_case(&m6, true, None, hasher) {
        return 0xDEAD_0015;
    }

    // 7. Invalid immutable global.set -> ImmutableGlobal
    let m7 = WasmModBuilder::build_single_func_module(
        &[],
        &[],
        &[],
        &[0x41, 0x01, 0x24, 0x00, 0x0b],
        false,
        false,
        Some(false),
    );
    if !check_case(&m7, false, Some(ValidationError::ImmutableGlobal), hasher) {
        return 0xDEAD_0016;
    }

    // 8. Invalid load alignment > natural (i32.load align=3 > log2(4)=2) -> InvalidAlignment
    let m8 = WasmModBuilder::build_single_func_module(
        &[],
        &[0x7f],
        &[],
        &[0x41, 0x00, 0x28, 0x03, 0x00, 0x0b],
        true,
        false,
        None,
    );
    if !check_case(&m8, false, Some(ValidationError::InvalidAlignment), hasher) {
        return 0xDEAD_0017;
    }

    // 9. Trailing operands left on stack at `end` -> TrailingOperands
    let m9 = WasmModBuilder::build_single_func_module(
        &[],
        &[0x7f],
        &[],
        &[0x41, 0x01, 0x41, 0x02, 0x0b],
        false,
        false,
        None,
    );
    if !check_case(&m9, false, Some(ValidationError::TrailingOperands), hasher) {
        return 0xDEAD_0018;
    }

    // 10. Stack underflow -> StackUnderflow
    let m10 = WasmModBuilder::build_single_func_module(
        &[],
        &[0x7f],
        &[],
        &[0x41, 0x01, 0x6a, 0x0b],
        false,
        false,
        None,
    );
    if !check_case(&m10, false, Some(ValidationError::StackUnderflow), hasher) {
        return 0xDEAD_0019;
    }

    0
}

fn generate_complex_valid_module(rng: &mut u64, blocks: usize) -> Vec<u8> {
    let mut code = Vec::with_capacity(512);
    // locals: 0 (param i32), 1 (param i64), 2 (local i32), 3 (local f64)
    for b in 0..blocks {
        let kind = next_rand(rng) % 5;
        match kind {
            0 => {
                // Polymorphic dead branch with unreachable + arbitrary stack ops inside block
                code.extend_from_slice(&[0x02, 0x7f]); // block i32
                code.push(0x00); // unreachable
                code.push(0x1a); // drop (pops Unknown)
                code.extend_from_slice(&[0x41, (b as u8) & 0x3f]); // i32.const
                code.push(0x1b); // select (pops i32, i32, Unknown -> pushes i32)
                code.push(0x0b); // end
                code.push(0x1a); // drop
            }
            1 => {
                // Typed if/else producing i64, then wrapping and storing to memory
                code.extend_from_slice(&[0x20, 0x00, 0x04, 0x7e]); // local.get 0; if i64
                code.extend_from_slice(&[0x20, 0x01, 0x42, 0x03, 0x7c]); // local.get 1; i64.const 3; i64.add
                code.push(0x05); // else
                code.extend_from_slice(&[0x20, 0x01, 0x42, 0x07, 0x7e]); // i64.mul
                code.push(0x0b); // end if
                code.push(0xa7); // i32.wrap_i64
                code.extend_from_slice(&[0x21, 0x02]); // local.set 2
            }
            2 => {
                // Loop with br_if and br backedge + nested block exit
                code.extend_from_slice(&[0x02, 0x40, 0x03, 0x40]); // block; loop
                code.extend_from_slice(&[0x20, 0x02, 0x45, 0x0d, 0x01]); // local.get 2; i32.eqz; br_if 1
                code.extend_from_slice(&[0x20, 0x02, 0x41, 0x01, 0x6b, 0x22, 0x02]); // sub 1; tee 2
                code.extend_from_slice(&[0x0d, 0x00]); // br_if 0
                code.extend_from_slice(&[0x0b, 0x0b]); // end loop; end block
            }
            3 => {
                // Memory load/store & global update + f64 arithmetic
                code.extend_from_slice(&[0x41, 0x10, 0x20, 0x02, 0x36, 0x02, 0x00]); // i32.store
                code.extend_from_slice(&[0x41, 0x10, 0x28, 0x02, 0x00]); // i32.load
                code.extend_from_slice(&[0x24, 0x00]); // global.set 0
                code.extend_from_slice(&[0x20, 0x03, 0xb7]); // local.get 3 -> wait: f64? 0xb7 is f64.convert_i32_s!
                code.pop(); // remove 0xb7
                code.extend_from_slice(&[0x44, 0, 0, 0, 0, 0, 0, 0xf0, 0x3f, 0xa0]); // f64.const 1.0; f64.add
                code.extend_from_slice(&[0x21, 0x03]); // local.set 3
            }
            _ => {
                // Multi-target br_table across 3 identical i32 blocks
                code.extend_from_slice(&[0x02, 0x7f, 0x02, 0x7f, 0x02, 0x7f]);
                code.extend_from_slice(&[0x41, 0x2a, 0x20, 0x00, 0x0e, 0x02, 0x00, 0x01, 0x02]);
                code.extend_from_slice(&[0x0b, 0x41, 0x01, 0x6a, 0x0b, 0x41, 0x02, 0x73, 0x0b]);
                code.push(0x1a); // drop
            }
        }
    }
    code.extend_from_slice(&[0x20, 0x02, 0x23, 0x00, 0x6a, 0x0b]);
    WasmModBuilder::build_single_func_module(
        &[0x7f, 0x7e],
        &[0x7f],
        &[(1, 0x7f), (1, 0x7c)],
        &code,
        true,
        true,
        Some(true),
    )
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut hasher = Xxh64::new(0x5741_534d_5641_4c31);
    let kat_err = verify_kat_suite(&mut hasher);
    if kat_err != 0 {
        return kat_err;
    }

    let mut rng: u64 = 0x243f6a8885a308d3;

    // Synthesize 48 complex modules, validate both clean and mutated variants,
    // and assert 100% pass/fail agreement with wasmparser's WASM1 validator!
    for round in 0..48u32 {
        let n_blocks = 4 + (next_rand(&mut rng) % 10) as usize;
        let mod_bytes = generate_complex_valid_module(&mut rng, n_blocks);

        // Clean check
        let self_ok = validate_wasm_mvp(&mod_bytes);
        let wp_ok = validate_with_wasmparser(&mod_bytes);
        if self_ok.is_err() || !wp_ok {
            return 0xDEAD_0020;
        }
        let st = self_ok.unwrap();
        hasher.update(&st.checked_ops.to_le_bytes());
        hasher.update(&st.max_opd_depth.to_le_bytes());
        hasher.update(&st.polymorphic_pops.to_le_bytes());
        hasher.update(&st.branch_checks.to_le_bytes());

        // Adversarial mutation inside code payload
        if mod_bytes.len() > 48 {
            let mut mutated = mod_bytes.clone();
            let idx = 36 + (next_rand(&mut rng) as usize % (mutated.len() - 40));
            mutated[idx] = match round % 4 {
                0 => 0x05, // stray else
                1 => 0x0b, // premature end
                2 => 0x1a, // extra drop
                _ => 0x7e, // i64.mul type mismatch
            };
            let s_res = validate_wasm_mvp(&mutated);
            let w_res = validate_with_wasmparser(&mutated);
            // Both validators must agree on validity!
            if s_res.is_ok() != w_res {
                return 0xDEAD_0021;
            }
            let tag: u8 = match s_res {
                Ok(_) => 0xff,
                Err(e) => e as u8,
            };
            hasher.update(&[tag]);
        }
    }

    hasher.digest()
}
