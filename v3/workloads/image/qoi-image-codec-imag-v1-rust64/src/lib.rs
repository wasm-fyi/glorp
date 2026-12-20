#![no_std]

extern crate alloc;

mod alloc_bump;

use alloc::vec;
use alloc::vec::Vec;
use core::panic::PanicInfo;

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
fn fnv1a64_bytes(mut h: u64, data: &[u8]) -> u64 {
    for &b in data {
        h ^= b as u64;
        h = h.wrapping_mul(1099511628211);
    }
    h
}

#[inline]
fn fnv1a64_u64(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h.wrapping_mul(1099511628211)
}

fn generate_rgba_corpus(w: u32, h: u32) -> Vec<u8> {
    let mut pixels = Vec::with_capacity((w * h * 4) as usize);
    for y in 0..h {
        for x in 0..w {
            let (r, g, b, a) = if x >= 16 && x < 48 && y >= 16 && y < 48 {
                // Solid runs (exercises QOI_OP_RUN)
                (40u8, 120u8, 220u8, 255u8)
            } else if y < 48 {
                // Smooth luma-correlated gradients (exercises QOI_OP_DIFF & QOI_OP_LUMA)
                let base = ((x + y) & 0xFF) as u8;
                (base, base.wrapping_add(3), base.wrapping_sub(2), 255u8)
            } else if x < 48 {
                // Small 16-color palette tiles (exercises QOI_OP_INDEX 64-entry running array)
                let idx = ((x >> 2) ^ (y >> 2)) & 15;
                (
                    (idx * 17) as u8,
                    (255 - idx * 13) as u8,
                    ((idx * 37) & 0xFF) as u8,
                    240u8,
                )
            } else {
                // High-contrast noisy regions with varying alpha (exercises QOI_OP_RGB & QOI_OP_RGBA)
                let v = (x.wrapping_mul(73) ^ y.wrapping_mul(139)) as u8;
                (v, v.rotate_left(3), v.wrapping_add(91), 128 + ((x ^ y) & 127) as u8)
            };
            pixels.push(r);
            pixels.push(g);
            pixels.push(b);
            pixels.push(a);
        }
    }
    pixels
}

fn generate_rgb_corpus(w: u32, h: u32) -> Vec<u8> {
    let mut pixels = Vec::with_capacity((w * h * 3) as usize);
    for y in 0..h {
        for x in 0..w {
            let r = ((x * 3 + y) & 0xFF) as u8;
            let g = ((y * 5 + (x >> 1)) & 0xFF) as u8;
            let b = (((x ^ y) * 7) & 0xFF) as u8;
            pixels.push(r);
            pixels.push(g);
            pixels.push(b);
        }
    }
    pixels
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    alloc_bump::reset_heap();

    let mut hash: u64 = 14695981039346656037;

    // 1. RGBA8 96x96 encode + decode + bit-exact roundtrip
    {
        let w = 96u32;
        let h = 96u32;
        let pixels = generate_rgba_corpus(w, h);
        let encoded = match qoi::encode_to_vec(&pixels, w, h) {
            Ok(v) => v,
            Err(_) => return 1,
        };
        let (hdr, decoded) = match qoi::decode_to_vec(&encoded) {
            Ok(v) => v,
            Err(_) => return 2,
        };
        if hdr.width != w || hdr.height != h || decoded != pixels {
            return 3;
        }
        hash = fnv1a64_u64(hash, encoded.len() as u64);
        hash = fnv1a64_bytes(hash, &encoded);
        hash = fnv1a64_bytes(hash, &decoded);
    }

    // 2. RGB8 80x80 encode_to_buf + decode_to_buf + bit-exact roundtrip
    {
        let w = 80u32;
        let h = 80u32;
        let pixels = generate_rgb_corpus(w, h);
        let max_len = qoi::encode_max_len(w, h, qoi::Channels::Rgb);
        let mut enc_buf = vec![0u8; max_len];
        let enc_len = match qoi::encode_to_buf(&mut enc_buf, &pixels, w, h) {
            Ok(n) => n,
            Err(_) => return 4,
        };
        let mut dec_buf = vec![0u8; (w * h * 3) as usize];
        let hdr = match qoi::decode_to_buf(&mut dec_buf, &enc_buf[..enc_len]) {
            Ok(h) => h,
            Err(_) => return 5,
        };
        if hdr.width != w || hdr.height != h || dec_buf != pixels {
            return 6;
        }
        hash = fnv1a64_u64(hash, enc_len as u64);
        hash = fnv1a64_bytes(hash, &enc_buf[..enc_len]);
        hash = fnv1a64_bytes(hash, &dec_buf);
    }

    hash
}
