#![no_std]

extern crate alloc;

mod alloc_bump;
mod lattice;
mod tests_gen;

use alloc_bump::reset_heap;
use core::arch::wasm32::*;
use core::panic::PanicInfo;
use lattice::validate_polymorphic_module;
use tests_gen::build_poly_stress_cases;
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn simd_mix_bytes(bytes: &[u8]) -> u64 {
    let mut acc = u32x4(0x9E3779B9, 0x85EBCA6B, 0xC2B2AE35, 0x27D4EB2F);
    let mul = u32x4(0x85EBCA77, 0xC2B2AE3D, 0x27D4EB2F, 0x165667B1);
    let mut i = 0usize;
    while i + 16 <= bytes.len() {
        let v = unsafe { v128_load(bytes.as_ptr().add(i) as *const v128) };
        acc = u32x4_add(u32x4_mul(v128_xor(acc, v), mul), u32x4_splat(1));
        i += 16;
    }
    let a = u32x4_extract_lane::<0>(acc) as u64;
    let b = u32x4_extract_lane::<1>(acc) as u64;
    let c = u32x4_extract_lane::<2>(acc) as u64;
    let d = u32x4_extract_lane::<3>(acc) as u64;
    let mut h = (a << 32) ^ b ^ (c << 17) ^ d;
    while i < bytes.len() {
        h = (h ^ bytes[i] as u64).wrapping_mul(1099511628211);
        i += 1;
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let cases = build_poly_stress_cases();
    let mut hasher = Xxh64::new(0x517CC1B727220A95);

    for _rep in 0..8u32 {
        for tc in &cases {
            let res = validate_polymorphic_module(&tc.bytes);

            if res.wp_wasm2_ok != tc.expected_valid || res.lattice_ok != tc.expected_valid {
                return 0xDEAD0000u64 | (tc.id as u64);
            }
            if tc.expected_valid && res.wp_wasm1_ok {
                return 0xDEAD1000u64 | (tc.id as u64);
            }

            hasher.update(&tc.id.to_le_bytes());
            hasher.update(&[
                if res.wp_wasm2_ok { 1 } else { 0 },
                if res.lattice_ok { 1 } else { 0 },
            ]);
            hasher.update(&res.poly_ops_seen.to_le_bytes());
            hasher.update(&res.br_table_targets_unified.to_le_bytes());
            hasher.update(&res.typed_selects_checked.to_le_bytes());
            hasher.update(&res.untyped_selects_checked.to_le_bytes());
            hasher.update(&simd_mix_bytes(&tc.bytes).to_le_bytes());
        }
    }

    hasher.digest()
}
