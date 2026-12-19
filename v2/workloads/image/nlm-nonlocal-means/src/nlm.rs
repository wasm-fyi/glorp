use core::arch::wasm32::*;
use crate::lut::ExpLut;
use crate::scene::{RgbaF32, H, PIXELS, W};

pub const SAT_W: usize = W + 1;
pub const SAT_H: usize = H + 1;
pub const SAT_LEN: usize = SAT_W * SAT_H;

const R_PATCH: isize = 2; // 5x5 patch
const R_SEARCH: isize = 5; // 11x11 search neighborhood

#[inline(always)]
fn clamp_coord(v: isize, hi: usize) -> usize {
    if v < 0 {
        0
    } else if (v as usize) >= hi {
        hi - 1
    } else {
        v as usize
    }
}

pub unsafe fn run_integral_nlm(
    src: &[RgbaF32; PIXELS],
    lut: &ExpLut,
    h_param: f32,
    diff_plane: &mut [f32; PIXELS],
    sat: &mut [f32; SAT_LEN],
    acc_rgb: &mut [RgbaF32; PIXELS],
    acc_w: &mut [f32; PIXELS],
    out_rgba8: &mut [u8; PIXELS * 4],
) {
    // Initialize accumulators with center pixel weight = 1.0
    for i in 0..PIXELS {
        acc_rgb[i] = src[i];
        acc_w[i] = 1.0;
    }

    let patch_area = ((2 * R_PATCH + 1) * (2 * R_PATCH + 1)) as f32;
    // Normalize squared Euclidean RGB distance over 3 channels * patch_area * h^2
    let inv_norm = 1.0 / (3.0 * patch_area * h_param * h_param);

    // Zero top row & left col of SAT once
    for x in 0..SAT_W {
        sat[x] = 0.0;
    }
    for y in 0..SAT_H {
        sat[y * SAT_W] = 0.0;
    }

    // Darbon's shifted integral-image NLM loop over half-offsets (process (dx,dy) and (-dx,-dy) via symmetric shift)
    for dy in -R_SEARCH..=R_SEARCH {
        for dx in -R_SEARCH..=R_SEARCH {
            if dx == 0 && dy == 0 {
                continue;
            }

            // 1. Shifted squared difference plane via SIMD128 f32x4
            for y in 0..H {
                let sy = clamp_coord(y as isize + dy, H);
                let row_off = y * W;
                let s_row_off = sy * W;
                for x in 0..W {
                    let sx = clamp_coord(x as isize + dx, W);
                    let p0 = v128_load(src.as_ptr().add(row_off + x) as *const v128);
                    let p1 = v128_load(src.as_ptr().add(s_row_off + sx) as *const v128);
                    let d = f32x4_sub(p0, p1);
                    let d2 = f32x4_mul(d, d);
                    // Alpha is always 1.0 in both pixels, so d2[3] == 0.0
                    let s = f32x4_extract_lane::<0>(d2)
                        + f32x4_extract_lane::<1>(d2)
                        + f32x4_extract_lane::<2>(d2);
                    diff_plane[row_off + x] = s;
                }
            }

            // 2. Build 2D Summed-Area Table (SAT)
            for y in 0..H {
                let mut row_sum = 0.0f32;
                let d_row = y * W;
                let s_prev = y * SAT_W;
                let s_curr = (y + 1) * SAT_W;
                for x in 0..W {
                    row_sum += diff_plane[d_row + x];
                    sat[s_curr + x + 1] = sat[s_prev + x + 1] + row_sum;
                }
            }

            // 3. O(1) patch SSD evaluation + LUT weight + SIMD128 weighted accumulation
            for y in 0..H {
                let y0 = if (y as isize) > R_PATCH { (y as isize - R_PATCH) as usize } else { 0 };
                let y1 = if y + (R_PATCH as usize) < H { y + (R_PATCH as usize) + 1 } else { H };
                let sy = clamp_coord(y as isize + dy, H);

                let sat_r0 = y0 * SAT_W;
                let sat_r1 = y1 * SAT_W;
                let dst_row = y * W;
                let src_row = sy * W;

                for x in 0..W {
                    let x0 = if (x as isize) > R_PATCH { (x as isize - R_PATCH) as usize } else { 0 };
                    let x1 = if x + (R_PATCH as usize) < W { x + (R_PATCH as usize) + 1 } else { W };

                    let area = ((y1 - y0) * (x1 - x0)) as f32;
                    let ssd = sat[sat_r1 + x1] - sat[sat_r0 + x1] - sat[sat_r1 + x0] + sat[sat_r0 + x0];
                    // Scale edge patches uniformly to full patch_area
                    let scaled_ssd = ssd * (patch_area / area);
                    let w = lut.lookup(scaled_ssd * inv_norm);

                    let sx = clamp_coord(x as isize + dx, W);
                    let dst_ptr = acc_rgb.as_mut_ptr().add(dst_row + x) as *mut v128;
                    let cur = v128_load(dst_ptr);
                    let px = v128_load(src.as_ptr().add(src_row + sx) as *const v128);
                    let weighted = f32x4_mul(px, f32x4_splat(w));
                    v128_store(dst_ptr, f32x4_add(cur, weighted));
                    acc_w[dst_row + x] += w;
                }
            }
        }
    }

    // 4. Normalize and quantize to RGBA8 via SIMD128 i32x4_trunc_sat_f32x4
    let v_zero = f32x4_splat(0.0);
    let v_255 = f32x4_splat(255.0);
    let v_half = f32x4_splat(0.5);

    for i in 0..PIXELS {
        let inv_w = f32x4_splat(1.0 / acc_w[i]);
        let norm = f32x4_mul(v128_load(acc_rgb.as_ptr().add(i) as *const v128), inv_w);
        let clamped = f32x4_min(f32x4_max(norm, v_zero), f32x4_splat(1.0));
        let scaled = f32x4_add(f32x4_mul(clamped, v_255), v_half);
        let q = i32x4_trunc_sat_f32x4(scaled);
        out_rgba8[i * 4] = i32x4_extract_lane::<0>(q) as u8;
        out_rgba8[i * 4 + 1] = i32x4_extract_lane::<1>(q) as u8;
        out_rgba8[i * 4 + 2] = i32x4_extract_lane::<2>(q) as u8;
        out_rgba8[i * 4 + 3] = 255;
    }
}

pub fn compute_mse_u8_vs_clean(clean: &[RgbaF32; PIXELS], out_rgba8: &[u8; PIXELS * 4]) -> u64 {
    let mut sum_sq = 0.0f64;
    for i in 0..PIXELS {
        let r = (out_rgba8[i * 4] as f64) * (1.0 / 255.0);
        let g = (out_rgba8[i * 4 + 1] as f64) * (1.0 / 255.0);
        let b = (out_rgba8[i * 4 + 2] as f64) * (1.0 / 255.0);
        let dr = r - (clean[i].r as f64);
        let dg = g - (clean[i].g as f64);
        let db = b - (clean[i].b as f64);
        sum_sq += dr * dr + dg * dg + db * db;
    }
    let mse = sum_sq / ((PIXELS * 3) as f64);
    (mse * 1_000_000_000.0) as u64
}

pub fn compute_mse_f32_vs_clean(clean: &[RgbaF32; PIXELS], noisy: &[RgbaF32; PIXELS]) -> u64 {
    let mut sum_sq = 0.0f64;
    for i in 0..PIXELS {
        let dr = (noisy[i].r - clean[i].r) as f64;
        let dg = (noisy[i].g - clean[i].g) as f64;
        let db = (noisy[i].b - clean[i].b) as f64;
        sum_sq += dr * dr + dg * dg + db * db;
    }
    let mse = sum_sq / ((PIXELS * 3) as f64);
    (mse * 1_000_000_000.0) as u64
}
