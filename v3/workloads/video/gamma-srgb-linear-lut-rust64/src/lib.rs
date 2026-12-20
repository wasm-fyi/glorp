#![no_std]

extern crate alloc;

mod alloc_bump;
mod lut;

use alloc::vec;
use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use libm::fabsf;
use lut::SrgbLut;
use xxhash_rust::xxh64::Xxh64;

const FRAME_W: usize = 128;
const FRAME_H: usize = 96;
const PIXEL_COUNT: usize = FRAME_W * FRAME_H;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn verify_kat(luts: &SrgbLut) -> bool {
    // 1. Exact endpoints
    if luts.to_linear(0) != 0.0f32 || fabsf(luts.to_linear(255) - 1.0f32) > 1e-6 {
        return false;
    }
    if luts.to_srgb(0.0f32) != 0 || luts.to_srgb(1.0f32) != 255 {
        return false;
    }

    // 2. Mid-grey sRGB 128 -> ~0.21586 linear (NOT naive 0.5^2.2 = 0.2176)
    let mid = luts.to_linear(128);
    if fabsf(mid - 0.2158605f32) > 1e-4 {
        return false;
    }

    // 3. Round-trip monotonic accuracy across all 256 sRGB code points
    let mut prev_lin = -1.0f32;
    let mut v: usize = 0;
    while v < 256 {
        let lin = luts.to_linear(v as u8);
        if lin <= prev_lin {
            return false;
        }
        prev_lin = lin;
        let rt = luts.to_srgb(lin) as i32;
        if (rt - (v as i32)).abs() > 1 {
            return false;
        }
        v += 1;
    }

    true
}

fn synthesize_srgb_frame(buf: &mut [u8], frame_idx: usize) {
    for y in 0..FRAME_H {
        for x in 0..FRAME_W {
            let idx = (y * FRAME_W + x) * 3;
            let fx = (x + frame_idx * 5) & 255;
            let fy = (y + frame_idx * 3) & 255;
            let checker = if ((x >> 3) ^ (y >> 3)) & 1 != 0 { 42 } else { 0 };
            buf[idx] = ((fx * 2 + checker) & 255) as u8;
            buf[idx + 1] = ((fy * 2 + ((x ^ y) & 31)) & 255) as u8;
            buf[idx + 2] = (((255 - fx) + checker) & 255) as u8;
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let luts = SrgbLut::build();
    if !verify_kat(&luts) {
        return 0xDEAD0001;
    }

    let mut srgb_in = vec![0u8; PIXEL_COUNT * 3];
    let mut lin_rgb = vec![0.0f32; PIXEL_COUNT * 3];
    let mut srgb_out = vec![0u8; PIXEL_COUNT * 3];
    let mut half_out = vec![0u8; (FRAME_W / 2) * (FRAME_H / 2) * 3];

    let mut hasher = Xxh64::new(0x9E3779B97F4A7C15);

    // Process 4 frames: decode sRGB -> linear exposure & 3x3 Rec.709 color grade -> encode sRGB
    // plus physically-correct linear-light 2x2 box downsampling.
    let exposures = [0.85f32, 1.0f32, 1.25f32, 0.65f32];
    for (frame_idx, &exp) in exposures.iter().enumerate() {
        synthesize_srgb_frame(&mut srgb_in, frame_idx);

        // Decode + linear-light matrix grade (warm/cool shift + exposure gain)
        for p in 0..PIXEL_COUNT {
            let base = p * 3;
            let r = luts.to_linear(srgb_in[base]) * exp;
            let g = luts.to_linear(srgb_in[base + 1]) * exp;
            let b = luts.to_linear(srgb_in[base + 2]) * exp;

            // Linear color matrix (Rec.709 saturation & white-balance tweak)
            let lr = 1.06f32 * r - 0.04f32 * g - 0.02f32 * b;
            let lg = -0.03f32 * r + 1.05f32 * g - 0.02f32 * b;
            let lb = -0.02f32 * r - 0.05f32 * g + 1.07f32 * b;

            lin_rgb[base] = lr;
            lin_rgb[base + 1] = lg;
            lin_rgb[base + 2] = lb;

            srgb_out[base] = luts.to_srgb(lr);
            srgb_out[base + 1] = luts.to_srgb(lg);
            srgb_out[base + 2] = luts.to_srgb(lb);
        }

        // Linear-light 2x2 downscale (avoids gamma-darkening artifacts) -> sRGB encode
        let hw = FRAME_W / 2;
        let hh = FRAME_H / 2;
        for hy in 0..hh {
            for hx in 0..hw {
                let y0 = hy * 2;
                let x0 = hx * 2;
                let p00 = (y0 * FRAME_W + x0) * 3;
                let p01 = p00 + 3;
                let p10 = ((y0 + 1) * FRAME_W + x0) * 3;
                let p11 = p10 + 3;
                let dst = (hy * hw + hx) * 3;
                for c in 0..3 {
                    let avg = 0.25f32
                        * (lin_rgb[p00 + c]
                            + lin_rgb[p01 + c]
                            + lin_rgb[p10 + c]
                            + lin_rgb[p11 + c]);
                    half_out[dst + c] = luts.to_srgb(avg);
                }
            }
        }

        hasher.update(&srgb_out);
        hasher.update(&half_out);
    }

    hasher.digest()
}
