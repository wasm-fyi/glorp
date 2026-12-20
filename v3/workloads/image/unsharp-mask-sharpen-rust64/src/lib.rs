#![no_std]

extern crate alloc;

mod alloc_bump;
mod unsharp;

use core::panic::PanicInfo;
use xxhash_rust::xxh3::xxh3_64;

use crate::unsharp::{generate_test_image, unsharp_mask_sharpen, UnsharpParams};

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let presets = [
        UnsharpParams {
            amount_q8: 256,
            threshold_q4: 48,
            halo_margin_q4: 160,
        },
        UnsharpParams {
            amount_q8: 448,
            threshold_q4: 24,
            halo_margin_q4: 240,
        },
        UnsharpParams {
            amount_q8: 512,
            threshold_q4: 0,
            halo_margin_q4: 128,
        },
    ];

    let img_a = generate_test_image(96, 96, 0x101);
    let img_b = generate_test_image(80, 64, 0x202);

    let mut digest = 0xcbf2_9ce4_8422_2325u64;
    for &(img, w, h) in &[(&img_a, 96usize, 96usize), (&img_b, 80usize, 64usize)] {
        for &p in &presets {
            let res = unsharp_mask_sharpen(img, w, h, p);
            let h_buf = xxh3_64(&res.out_rgba);
            digest ^= h_buf.rotate_left(7);
            digest = digest
                .wrapping_mul(0x100_0000_01b3)
                ^ ((res.suppressed_pixels as u64) << 32)
                ^ ((res.halo_clamped_pixels as u64) << 16)
                ^ res.detail_energy;
        }
    }
    digest
}
