#![no_std]

extern crate alloc;

mod alloc_bump;
mod bitstream;
mod transforms;
mod vp8l;

use alloc::vec;
use alloc::vec::Vec;
use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use crc32fast::Hasher as Crc32;
use vp8l::{decode_vp8l, encode_vp8l};
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

fn synthesize_gradient_ui(w: usize, h: usize) -> Vec<u32> {
    let mut img = vec![0u32; w * h];
    for y in 0..h {
        for x in 0..w {
            let mut r = ((x * 2 + y) & 0xFF) as i32;
            let mut g = ((x + y * 2 + 30) & 0xFF) as i32;
            let mut b = ((x.wrapping_sub(y) + 128) & 0xFF) as i32;
            let mut a = 255i32;

            // Soft rounded panel overlay with alpha gradient
            let dx = x as i32 - (w as i32 / 2);
            let dy = y as i32 - (h as i32 / 2);
            let d2 = dx * dx + dy * dy;
            if d2 < 900 {
                r = (r + 180) >> 1;
                g = (g + 220) >> 1;
                b = (b + 245) >> 1;
            } else if d2 < 1200 {
                a = 192;
                r = 32;
                g = 64;
                b = 96;
            }
            // Crisp UI grid lines
            if (x & 15) == 0 || (y & 15) == 0 {
                r = (r + 24).min(255);
                g = (g + 32).min(255);
                b = (b + 16).min(255);
            }
            img[y * w + x] =
                ((a as u32) << 24) | ((r as u32) << 16) | ((g as u32) << 8) | (b as u32);
        }
    }
    img
}

fn synthesize_indexed_sprites(w: usize, h: usize) -> Vec<u32> {
    let mut palette = [0u32; 32];
    let mut rng = 0x517C_C1B7u32;
    for slot in &mut palette {
        rng ^= rng << 13;
        rng ^= rng >> 17;
        rng ^= rng << 5;
        *slot = 0xFF00_0000 | (rng & 0x00FF_FFFF);
    }
    palette[0] = 0x0000_0000;
    palette[1] = 0xFF1E_293B;
    palette[2] = 0xFF38_BDF8;
    palette[3] = 0xFFF4_3F5E;

    let mut img = vec![0u32; w * h];
    for y in 0..h {
        for x in 0..w {
            let tx = x >> 4;
            let ty = y >> 4;
            let lx = x & 15;
            let ly = y & 15;
            let idx = if lx == 0 || ly == 0 || lx == 15 || ly == 15 {
                1
            } else if ((lx - 8) * (lx - 8) + (ly - 8) * (ly - 8)) < 25 {
                2 + ((tx + ty) & 15)
            } else if (lx ^ ly) & 3 == 0 {
                3 + ((tx * 3 + ty * 5) & 7)
            } else {
                0
            };
            img[y * w + x] = palette[idx];
        }
    }
    img
}

fn verify_kat() -> bool {
    let w = 16usize;
    let h = 16usize;
    let mut img = vec![0u32; w * h];
    for y in 0..h {
        for x in 0..w {
            img[y * w + x] = 0xFF00_0000 | (((x * 13) as u32) << 16) | (((y * 15) as u32) << 8) | ((x + y) as u32 * 7);
        }
    }
    let enc = encode_vp8l(&img, w, h, false);
    let Some((dw, dh, dec)) = decode_vp8l(&enc) else {
        return false;
    };
    dw == w && dh == h && dec == img
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    if !verify_kat() {
        return 0xDEAD_0001;
    }

    let mut xxh = Xxh64::new(0x1357_9BDF_2468_ACE0);
    let mut crc = Crc32::new();

    // 1. 96x96 truecolor gradient + geometric UI panel (Predictor + Cross-Color + SIMD Subtract-Green + Color-Cache + Meta-Huffman)
    let w1 = 96usize;
    let h1 = 96usize;
    let img1 = synthesize_gradient_ui(w1, h1);
    let enc1 = encode_vp8l(&img1, w1, h1, false);
    let Some((dw1, dh1, dec1)) = decode_vp8l(&enc1) else {
        return 0xDEAD_0010;
    };
    if dw1 != w1 || dh1 != h1 || dec1 != img1 {
        return 0xDEAD_0011;
    }

    crc.update(&enc1);
    xxh.update(&(enc1.len() as u64).to_le_bytes());
    xxh.update(&enc1);

    // 2. 96x96 32-color indexed sprite sheet (Color-Indexing palette transform + SIMD Subtract-Green + LZ77)
    let w2 = 96usize;
    let h2 = 96usize;
    let img2 = synthesize_indexed_sprites(w2, h2);
    let enc2 = encode_vp8l(&img2, w2, h2, true);
    let Some((dw2, dh2, dec2)) = decode_vp8l(&enc2) else {
        return 0xDEAD_0020;
    };
    if dw2 != w2 || dh2 != h2 || dec2 != img2 {
        return 0xDEAD_0021;
    }

    crc.update(&enc2);
    xxh.update(&(enc2.len() as u64).to_le_bytes());
    xxh.update(&enc2);

    let c32 = crc.finalize() as u64;
    xxh.digest() ^ (c32 << 32) ^ c32
}
