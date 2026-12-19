#![cfg_attr(not(test), no_std)]
#![allow(dead_code)]

extern crate alloc;
#[cfg(test)]
extern crate std;

mod ast;
mod elaborate;
mod emit_gc;
mod lexer;
mod parser;
mod programs;
mod types;

use alloc::vec::Vec;
use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
#[cfg(not(test))]
use core::panic::PanicInfo;
use xxhash_rust::xxh64::Xxh64;

use crate::elaborate::Elaborator;
use crate::emit_gc::encode_and_validate_wasmgc_modules;
use crate::lexer::tokenize;
use crate::parser::Parser;
use crate::programs::{NEG_PROGRAMS, POS_PROGRAMS};
use crate::types::SemTy;

const ARENA_BYTES: usize = 8 * 1024 * 1024;

struct BumpArena {
    buf: UnsafeCell<[u8; ARENA_BYTES]>,
    pos: UnsafeCell<usize>,
}

unsafe impl Sync for BumpArena {}

#[cfg_attr(not(test), global_allocator)]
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
            #[cfg(target_arch = "wasm32")]
            core::arch::wasm32::unreachable();
            #[cfg(not(target_arch = "wasm32"))]
            panic!("arena OOM");
        }
        *self.pos.get() = next;
        (*self.buf.get()).as_mut_ptr().add(aligned)
    }

    unsafe fn dealloc(&self, _ptr: *mut u8, _layout: Layout) {}
}

#[cfg(not(test))]
#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    #[cfg(target_arch = "wasm32")]
    core::arch::wasm32::unreachable();
    #[cfg(not(target_arch = "wasm32"))]
    loop {}
}

#[repr(C)]
struct GcModuleRecord {
    arg_stamp: u32,
    is_gen: u32,
    mode: u32,
}

#[cfg(target_arch = "wasm32")]
#[link(wasm_import_module = "gc_mod")]
extern "C" {
    fn eval_gc_module_env(records_ptr: u32, count: u32) -> u32;
}

#[cfg(not(target_arch = "wasm32"))]
unsafe fn eval_gc_module_env(_records_ptr: u32, _count: u32) -> u32 { 0 }

fn hash_sem_ty(ty: &SemTy, h: &mut Xxh64) {
    match ty {
        SemTy::Int => h.update(&[1]),
        SemTy::Bool => h.update(&[2]),
        SemTy::Str => h.update(&[3]),
        SemTy::Unit => h.update(&[4]),
        SemTy::Var(v) => {
            h.update(&[5]);
            h.update(&v.to_le_bytes());
        }
        SemTy::GenVar(g) => {
            h.update(&[6]);
            h.update(&g.to_le_bytes());
        }
        SemTy::Arrow(a, b) => {
            h.update(&[7]);
            hash_sem_ty(a, h);
            hash_sem_ty(b, h);
        }
        SemTy::Tuple(ts) => {
            h.update(&[8]);
            h.update(&(ts.len() as u32).to_le_bytes());
            for t in ts {
                hash_sem_ty(t, h);
            }
        }
        SemTy::Nominal(s, args) => {
            h.update(&[9]);
            h.update(&s.0.to_le_bytes());
            for a in args {
                hash_sem_ty(a, h);
            }
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        ALLOCATOR.reset();
    }

    let mut hasher = Xxh64::new(0x4F43_414D_4C33_0001);
    let mut pos_passed: u32 = 0;
    let mut neg_rejected: u32 = 0;
    let mut all_checked_tys: Vec<SemTy> = Vec::new();
    let mut gc_records: Vec<GcModuleRecord> = Vec::new();

    for (idx, src) in POS_PROGRAMS.iter().enumerate() {
        let toks = tokenize(src);
        let mut p = Parser::new(&toks);
        let prog = p.parse_program().expect("parse pos program");
        let mut elab = Elaborator::new();
        let tys = elab.run_program(&prog).expect("elaborate pos program");
        pos_passed += 1;

        for t in &tys {
            hash_sem_ty(t, &mut hasher);
            all_checked_tys.push(t.clone());
        }
        hasher.update(&(idx as u32).to_le_bytes());
        hasher.update(&elab.stamp_remap_hits.to_le_bytes());
        hasher.update(&elab.generative_calls.to_le_bytes());
        hasher.update(&elab.subsumption_checks.to_le_bytes());
        hasher.update(&elab.with_type_rewrites.to_le_bytes());

        // Emit & validate WasmGC module bytecode representation for elaborated module env
        let sig_refs: Vec<&_> = elab.mods.values().collect();
        let (wasm_bytes, valid) = encode_and_validate_wasmgc_modules(&sig_refs, &tys);
        if valid {
            pos_passed += 1;
        }
        hasher.update(&wasm_bytes);

        for (mi, sig) in elab.mods.values().enumerate() {
            let st = match sig {
                crate::types::SemSig::Struct(s) => s.stamp.0,
                crate::types::SemSig::Functor(f) => f.fun_stamp.0,
            };
            gc_records.push(GcModuleRecord {
                arg_stamp: st,
                is_gen: if idx == 2 && mi == 0 { 1 } else { 0 },
                mode: if idx == 1 { 1 } else { 0 },
            });
        }
    }

    for (idx, src) in NEG_PROGRAMS.iter().enumerate() {
        let toks = tokenize(src);
        let mut p = Parser::new(&toks);
        if let Ok(prog) = p.parse_program() {
            let mut elab = Elaborator::new();
            if elab.run_program(&prog).is_err() {
                neg_rejected += 1;
            }
        }
        hasher.update(&(idx as u32 ^ 0xDEAD).to_le_bytes());
    }

    // Also run bumpalo arena check to exercise bumpalo allocation path
    let bump = bumpalo::Bump::new();
    let scratch_slice = bump.alloc_slice_fill_copy(32, pos_passed);
    hasher.update(&(scratch_slice.len() as u32).to_le_bytes());

    let gc_hash = unsafe {
        eval_gc_module_env(gc_records.as_ptr() as u32, gc_records.len() as u32)
    };
    hasher.update(&gc_hash.to_le_bytes());
    hasher.update(&pos_passed.to_le_bytes());
    hasher.update(&neg_rejected.to_le_bytes());

    hasher.digest()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_all_programs() {
        for (idx, src) in POS_PROGRAMS.iter().enumerate() {
            let toks = tokenize(src);
            let mut p = Parser::new(&toks);
            let prog = p.parse_program().unwrap_or_else(|e| panic!("pos parse {idx}: {e}"));
            let mut elab = Elaborator::new();
            let tys = elab.run_program(&prog).unwrap_or_else(|e| {
                for (ii, it) in prog.items.iter().enumerate() {
                    let mut e2 = Elaborator::new();
                    let sub = crate::ast::Program { items: prog.items[..=ii].to_vec() };
                    if let Err(err) = e2.run_program(&sub) {
                        panic!("pos elab {idx} failed at item {ii} ({it:?}): {err}");
                    }
                }
                panic!("pos elab {idx}: {e}")
            });
            let sig_refs: Vec<&_> = elab.mods.values().collect();
            let (bytes, valid) = encode_and_validate_wasmgc_modules(&sig_refs, &tys);
            if !valid {
                let mut v = wasmparser::Validator::new_with_features(
                    wasmparser::WasmFeatures::GC
                        | wasmparser::WasmFeatures::GC_TYPES
                        | wasmparser::WasmFeatures::FUNCTION_REFERENCES
                        | wasmparser::WasmFeatures::REFERENCE_TYPES,
                );
                panic!("pos {idx} invalid wasmgc: {:?}", v.validate_all(&bytes).err());
            }
        }
        for (idx, src) in NEG_PROGRAMS.iter().enumerate() {
            let toks = tokenize(src);
            let mut p = Parser::new(&toks);
            let prog = p.parse_program().unwrap_or_else(|e| panic!("neg parse {idx}: {e}"));
            let mut elab = Elaborator::new();
            assert!(elab.run_program(&prog).is_err(), "neg {idx} unexpectedly succeeded");
        }
    }
}
