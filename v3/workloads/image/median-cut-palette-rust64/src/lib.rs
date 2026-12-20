#![no_std]

extern crate alloc;

mod alloc_bump;
mod quantize;

use alloc::vec::Vec;
use core::panic::PanicInfo;
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh3::xxh3_64;

use crate::quantize::{build_histogram_5bit, median_cut_palette, remap_image_nearest};

const IMG_W: usize = 160;
const IMG_H: usize = 120;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn clamp_u8(v: i32) -> u8 {
    if v < 0 {
        0
    } else if v > 255 {
        255
    } else {
        v as u8
    }
}

fn synthesize_scene(w: usize, h: usize, seed: u64) -> Vec<u8> {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let mut rgb = Vec::with_capacity(w * h * 3);

    for y in 0..h {
        for x in 0..w {
            let xi = x as i32;
            let yi = y as i32;

            // Base sky-to-earth gradient
            let mut r = (xi * 240) / (w as i32 - 1);
            let mut g = (yi * 210) / (h as i32 - 1);
            let mut b = 230 - ((xi + yi) * 140) / ((w + h) as i32);

            // Warm crimson-gold orb
            let dx1 = xi - 50;
            let dy1 = yi - 42;
            let d1 = dx1 * dx1 + dy1 * dy1;
            if d1 < 784 {
                let s = 255 - (d1 * 180) / 784;
                r = s;
                g = (s * 2) / 3;
                b = s / 5;
            }

            // Emerald-violet shaded orb
            let dx2 = xi - 112;
            let dy2 = yi - 76;
            let d2 = dx2 * dx2 + dy2 * dy2;
            if d2 < 900 {
                let s = 255 - (d2 * 190) / 900;
                r = s / 3;
                g = s;
                b = (s * 4) / 5;
            }

            // Chromatic spectrum ribbon
            if xi + yi > 170 && xi + yi < 194 {
                r = (xi * 7) & 255;
                g = 255 - ((yi * 5) & 255);
                b = ((xi ^ yi) * 9) & 255;
            }

            let jitter = (rng.next_u32() & 7) as i32 - 3;
            rgb.push(clamp_u8(r + jitter));
            rgb.push(clamp_u8(g + jitter));
            rgb.push(clamp_u8(b + jitter));
        }
    }
    rgb
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let src_rgb = synthesize_scene(IMG_W, IMG_H, 0x7172_55AA_1234_9876);
    let mut bins = build_histogram_5bit(&src_rgb);
    let mut bins64 = bins.clone();

    // 1. Heckbert Median-Cut 256-color palette
    let pal256 = median_cut_palette(&mut bins, 256);
    let (qrgb_256, idx_256, sse_256) = remap_image_nearest(&src_rgb, &pal256);

    // Encode quantized RGB image to QOI and verify lossless decode round-trip
    let Ok(qoi_bytes) = qoi::encode_to_vec(&qrgb_256, IMG_W as u32, IMG_H as u32) else {
        return 0xDEAD_0001;
    };
    let Ok((hdr, decoded)) = qoi::decode_to_vec(&qoi_bytes) else {
        return 0xDEAD_0002;
    };
    if hdr.width != IMG_W as u32 || hdr.height != IMG_H as u32 || decoded != qrgb_256 {
        return 0xDEAD_0003;
    }

    // 2. Also build a tighter 64-color palette to exercise deeper box variance comparison
    let pal64 = median_cut_palette(&mut bins64, 64);
    let (_qrgb_64, idx_64, sse_64) = remap_image_nearest(&src_rgb, &pal64);

    if sse_64 < sse_256 {
        return 0xDEAD_0004;
    }

    let mut digest_input = Vec::with_capacity(pal256.len() * 3 + pal64.len() * 3 + idx_256.len() + idx_64.len() + 32);
    digest_input.extend_from_slice(&(pal256.len() as u32).to_le_bytes());
    digest_input.extend_from_slice(&(pal64.len() as u32).to_le_bytes());
    digest_input.extend_from_slice(&sse_256.to_le_bytes());
    digest_input.extend_from_slice(&sse_64.to_le_bytes());
    for c in &pal256 {
        digest_input.extend_from_slice(c);
    }
    for c in &pal64 {
        digest_input.extend_from_slice(c);
    }
    digest_input.extend_from_slice(&idx_256);
    digest_input.extend_from_slice(&idx_64);
    digest_input.extend_from_slice(&qoi_bytes);

    xxh3_64(&digest_input)
}
