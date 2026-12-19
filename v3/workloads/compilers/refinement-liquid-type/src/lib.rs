#![cfg_attr(not(test), no_std)]
#![allow(dead_code)]

extern crate alloc;
#[cfg(test)]
extern crate std;

mod emit_gc;
mod fourier_motzkin;
mod horn;
mod ir;

use alloc::vec::Vec;
use core::alloc::{GlobalAlloc, Layout};
use core::cell::UnsafeCell;
#[cfg(not(test))]
use core::panic::PanicInfo;
use xxhash_rust::xxh64::Xxh64;

use crate::emit_gc::encode_wasmgc_liquid_predicates;
use crate::horn::solve_liquid_types;
use crate::ir::build_ir_suite;

const ARENA_BYTES: usize = 16 * 1024 * 1024;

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

#[cfg(target_arch = "wasm32")]
#[link(wasm_import_module = "gc_liq")]
extern "C" {
    fn check_gc_qualifiers(recs_ptr: u32, count: u32, env_ptr: u32, env_len: u32) -> u32;
}

#[cfg(not(target_arch = "wasm32"))]
unsafe fn check_gc_qualifiers(_recs_ptr: u32, count: u32, _env_ptr: u32, _env_len: u32) -> u32 {
    count
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe {
        ALLOCATOR.reset();
    }

    let suite = build_ir_suite();
    let mut hasher = Xxh64::new(0x4C49_5155_4944_0003);
    let mut matches_expected: u32 = 0;

    // Sample valid runtime environment values for WasmGC predicate evaluation:
    // v0=16 (len), v1=0 (lo), v2=12 (hi), v3=5 (idx), v4=6, v5=8
    let sample_env: [i32; 8] = [16, 0, 12, 5, 6, 8, 4, 2];

    let bump = bumpalo::Bump::new();
    let mut all_recs: Vec<[i32; 6]> = Vec::new();

    for k in &suite {
        let res = solve_liquid_types(k);
        if res.safe == k.expected_safe {
            matches_expected += 1;
        }
        let stats: [u32; 7] = [
            k.name_tag,
            res.safe as u32,
            res.horn_clauses,
            res.fm_queries,
            res.weakened_quals,
            res.surviving_quals,
            res.safety_checks_passed ^ (res.safety_checks_failed << 16),
        ];
        for s in stats {
            hasher.update(&s.to_le_bytes());
        }

        let wasm_bytes = encode_wasmgc_liquid_predicates(&res.gc_records);
        hasher.update(&wasm_bytes);

        let gc_sat = unsafe {
            check_gc_qualifiers(
                res.gc_records.as_ptr() as u32,
                res.gc_records.len() as u32,
                sample_env.as_ptr() as u32,
                sample_env.len() as u32,
            )
        };
        hasher.update(&gc_sat.to_le_bytes());
        all_recs.extend_from_slice(&res.gc_records);
    }

    let tag_copy = bump.alloc_slice_fill_copy(16, matches_expected);
    hasher.update(&(tag_copy.len() as u32).to_le_bytes());
    hasher.update(&matches_expected.to_le_bytes());
    hasher.update(&(all_recs.len() as u32).to_le_bytes());
    hasher.digest()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_liquid_suite() {
        let suite = build_ir_suite();
        for (i, k) in suite.iter().enumerate() {
            let res = solve_liquid_types(k);
            assert_eq!(
                res.safe, k.expected_safe,
                "kernel {i} ({:#x}) safe={} expected={} passed={} failed={}",
                k.name_tag, res.safe, k.expected_safe, res.safety_checks_passed, res.safety_checks_failed
            );
        }
        let h1 = benchmark();
        let h2 = benchmark();
        assert_eq!(h1, h2);
    }
}
