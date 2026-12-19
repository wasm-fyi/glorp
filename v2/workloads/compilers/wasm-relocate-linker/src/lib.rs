#![no_std]

extern crate alloc;

mod alloc_bump;
mod linker;
mod objects;

use alloc_bump::reset_heap;
use core::arch::wasm32::*;
use core::panic::PanicInfo;
use linker::link_objects;
use objects::build_object_suite;
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn simd_checksum(bytes: &[u8]) -> u64 {
    let mut acc = u32x4(0x9e3779b9, 0x85ebca6b, 0xc2b2ae35, 0x27d4eb2f);
    let mul = u32x4(0x85ebca77, 0xc2b2ae3d, 0x27d4eb2f, 0x165667b1);
    let mut i = 0usize;
    while i + 16 <= bytes.len() {
        let v = unsafe { v128_load(bytes.as_ptr().add(i) as *const v128) };
        acc = u32x4_add(u32x4_mul(v128_xor(acc, v), mul), u32x4_splat(3));
        i += 16;
    }
    let a = u32x4_extract_lane::<0>(acc) as u64;
    let b = u32x4_extract_lane::<1>(acc) as u64;
    let c = u32x4_extract_lane::<2>(acc) as u64;
    let d = u32x4_extract_lane::<3>(acc) as u64;
    let mut h = (a << 32) ^ (b << 19) ^ (c << 7) ^ d;
    while i < bytes.len() {
        h = (h ^ bytes[i] as u64).wrapping_mul(1099511628211);
        i += 1;
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut hasher = Xxh64::new(0x94d049bb133111eb);
    for variant in 0..3u32 {
        let objs = build_object_suite(variant);
        let st = link_objects(&objs);

        hasher.update(&[if st.verified_ok { 1 } else { 0 }]);
        hasher.update(&st.merged_funcs.to_le_bytes());
        hasher.update(&st.merged_globals.to_le_bytes());
        hasher.update(&st.merged_data_bytes.to_le_bytes());
        hasher.update(&st.table_slots.to_le_bytes());
        hasher.update(&st.relocs_patched.to_le_bytes());
        hasher.update(&(st.linked_bytes.len() as u32).to_le_bytes());
        hasher.update(&st.linked_bytes);
        hasher.update(&simd_checksum(&st.linked_bytes).to_le_bytes());
    }

    hasher.digest()
}
