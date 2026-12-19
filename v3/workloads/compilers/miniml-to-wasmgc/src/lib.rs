#![no_std]
#![allow(dead_code)]

extern crate alloc;

mod ast;
mod closure;
mod codegen;
mod decision_tree;
mod eval;
mod lexer;
mod parser;
mod programs;
mod types;

use alloc::string::String;
use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
use core::panic::PanicInfo;
use xxhash_rust::xxh64::Xxh64;

use crate::closure::closure_convert;
use crate::codegen::emit_wasmgc_module;
use crate::eval::eval_cc_module;
use crate::lexer::tokenize;
use crate::parser::Parser;
use crate::programs::MINIML_SUITE;
use crate::types::{Ty, TypeInfer};

/// Deterministic 12 MiB resettable bump allocator for zero-import, 100%-idempotent Wasm execution.
const ARENA_BYTES: usize = 12 * 1024 * 1024;

struct BumpArena {
    buf: UnsafeCell<[u8; ARENA_BYTES]>,
    pos: UnsafeCell<usize>,
}

unsafe impl Sync for BumpArena {}

#[global_allocator]
static ALLOCATOR: BumpArena = BumpArena {
    buf: UnsafeCell::new([0u8; ARENA_BYTES]),
    pos: UnsafeCell::new(0),
};

impl BumpArena {
    #[inline]
    unsafe fn reset(&self) {
        *self.pos.get() = 0;
    }
}

unsafe impl GlobalAlloc for BumpArena {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let align = layout.align().max(8);
        let size = layout.size();
        let cur = *self.pos.get();
        let aligned = (cur + align - 1) & !(align - 1);
        let next = aligned + size;
        if next > ARENA_BYTES {
            core::arch::wasm32::unreachable();
        }
        *self.pos.get() = next;
        (*self.buf.get()).as_mut_ptr().add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {
        // Arena is reset cleanly at the start of every benchmark() call.
    }
}

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    #[cfg(target_arch = "wasm32")]
    core::arch::wasm32::unreachable();
    #[cfg(not(target_arch = "wasm32"))]
    loop {}
}

fn hash_ty(ty: &Ty, h: &mut Xxh64) {
    match ty {
        Ty::Int => h.update(&[1]),
        Ty::Bool => h.update(&[2]),
        Ty::Var(v) => {
            h.update(&[3]);
            h.update(&v.to_le_bytes());
        }
        Ty::Arrow(a, b) => {
            h.update(&[4]);
            hash_ty(a, h);
            hash_ty(b, h);
        }
        Ty::Tuple(ts) => {
            h.update(&[5, ts.len() as u8]);
            for t in ts {
                hash_ty(t, h);
            }
        }
        Ty::Adt(name, args) => {
            h.update(&[6]);
            h.update(name.as_bytes());
            h.update(&[args.len() as u8]);
            for a in args {
                hash_ty(a, h);
            }
        }
    }
}

fn compile_and_verify_program(name: &str, src: &str, hasher: &mut Xxh64) -> Result<(), String> {
    let tokens = tokenize(src)?;
    let mut parser = Parser::new(tokens);
    let ast = parser.parse_program()?;

    // Stage 1: Full Hindley-Milner Algorithm W type inference
    let typed = TypeInfer::new().infer_program(&ast)?;

    // Stage 2: Maranget decision-tree compilation + flat closure conversion
    let cc = closure_convert(&typed);

    // Stage 3: Emit real Wasm 3.0 GC binary module + validate via wasmparser (WASM3 pass / WASM2 reject)
    let artifact = emit_wasmgc_module(&cc)?;
    if !artifact.wasm3_valid || !artifact.wasm2_rejected {
        return Err(alloc::format!(
            "program {} failed Wasm 3.0 GC tier validation check",
            name
        ));
    }

    // Stage 4: Execute WasmGC closure/ADT/decision-tree semantics evaluator
    let eval_stats = eval_cc_module(&cc)?;

    // Mix all compiler outputs (inferred types, decision tree size, emitted WasmGC binary,
    // validation metadata, and evaluated runtime result) into the deterministic XXH64 digest
    hasher.update(name.as_bytes());
    hash_ty(&typed.main_ty, hasher);
    for (bname, bty) in &typed.inferred_schemes {
        hasher.update(bname.as_bytes());
        hash_ty(bty, hasher);
    }
    hasher.update(&(typed.unifications as u64).to_le_bytes());
    hasher.update(&(cc.total_dt_nodes as u64).to_le_bytes());
    hasher.update(&(artifact.rec_type_count as u64).to_le_bytes());
    hasher.update(&(artifact.func_count as u64).to_le_bytes());
    hasher.update(&(artifact.decoded_sections as u64).to_le_bytes());
    hasher.update(&artifact.wasm_bytes);
    hasher.update(&(eval_stats.result as i64).to_le_bytes());
    hasher.update(&eval_stats.closure_calls.to_le_bytes());
    hasher.update(&eval_stats.struct_allocs.to_le_bytes());
    hasher.update(&eval_stats.dt_dispatches.to_le_bytes());

    Ok(())
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        ALLOCATOR.reset();
    }

    let mut hasher = Xxh64::new(0x9e37_79b9_7f4a_7c15);
    for (name, src) in MINIML_SUITE {
        if compile_and_verify_program(name, src, &mut hasher).is_err() {
            #[cfg(target_arch = "wasm32")]
            core::arch::wasm32::unreachable();
            #[cfg(not(target_arch = "wasm32"))]
            return 0;
        }
    }
    hasher.digest()
}
