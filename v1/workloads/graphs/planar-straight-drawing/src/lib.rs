#![no_std]

extern crate alloc;

mod alloc_bump;
mod canonical;
mod corpus;
mod planar;
mod schnyder;
mod verify;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::canonical::compute_canonical_ordering;
use crate::corpus::build_flipped_triangulation;
use crate::schnyder::compute_schnyder_drawing;
use crate::verify::verify_straight_drawing;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn run_suite() -> u64 {
    let mut digest_buf = Vec::<u8>::with_capacity(8192);

    let cases: [(usize, usize, u64); 8] = [
        (4, 0, 0x1001),     // K4 base case
        (16, 40, 0x2002),   // Small triangulation
        (32, 120, 0x3003),  // Medium-small
        (48, 200, 0x4004),  // Medium
        (64, 320, 0x5005),  // Medium-large
        (96, 480, 0x6006),  // Large
        (128, 700, 0x7007), // Heavy
        (160, 900, 0x8008), // Heavy dense flips
    ];

    for (idx, &(n, flips, seed)) in cases.iter().enumerate() {
        let g = build_flipped_triangulation(n, flips, seed ^ 0x5343_484E_5944_4552);
        if !g.validate_triangulation() {
            return 0xDEAD_7000_0000_0000 | (idx as u64);
        }

        let Some(co) = compute_canonical_ordering(&g) else {
            return 0xDEAD_7100_0000_0000 | (idx as u64);
        };
        let Some(emb) = compute_schnyder_drawing(&g, &co) else {
            return 0xDEAD_7200_0000_0000 | (idx as u64);
        };

        if !verify_straight_drawing(&g, &emb) {
            return 0xDEAD_7300_0000_0000 | (idx as u64);
        }

        digest_buf.extend_from_slice(&(n as u32).to_le_bytes());
        for u in 0..n {
            digest_buf.extend_from_slice(&(co.order[u] as u16).to_le_bytes());
            digest_buf.extend_from_slice(&(emb.x[u] as i32).to_le_bytes());
            digest_buf.extend_from_slice(&(emb.y[u] as i32).to_le_bytes());
        }
    }

    xxh3_64(&digest_buf)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();
    run_suite()
}
