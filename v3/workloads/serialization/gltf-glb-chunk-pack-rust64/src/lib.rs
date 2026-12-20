#![no_std]
extern crate alloc;

mod arena;
mod glb;
mod gltf_schema;

use core::panic::PanicInfo;

use crate::arena::reset_arena;
use crate::glb::{pack_glb, unpack_and_validate_glb};
use crate::gltf_schema::build_scene_and_bin;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[inline]
fn fnv1a64(h: u64, v: u64) -> u64 {
    let mut x = h;
    for s in (0..64).step_by(8) {
        x ^= (v >> s) & 0xFF;
        x = x.wrapping_mul(1099511628211);
    }
    x
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_arena();

    let mut acc = 14695981039346656037u64;
    for seed in 0..4u32 {
        let (root, bin) = build_scene_and_bin(seed);
        let json_bytes = match serde_json::to_vec(&root) {
            Ok(v) => v,
            Err(_) => return 0xDEAD_0001,
        };
        let (glb, json_pad, bin_pad) = pack_glb(&json_bytes, &bin);
        let verified = match unpack_and_validate_glb(&glb) {
            Some(v) => v,
            None => return 0xDEAD_0002,
        };
        acc = fnv1a64(acc, verified);
        acc = fnv1a64(acc, ((json_pad as u64) << 32) | (bin_pad as u64));
        acc = fnv1a64(acc, glb.len() as u64);
    }
    acc
}
