use core::arch::wasm32::*;
use crate::image::{RgbaF32, HEIGHT, PIXELS, WIDTH};

#[inline(always)]
fn clamp_coord(v: isize, max: usize) -> usize {
    if v < 0 {
        0
    } else if (v as usize) >= max {
        max - 1
    } else {
        v as usize
    }
}

#[inline(always)]
unsafe fn load_px(buf: &[RgbaF32; PIXELS], x: usize, y: usize) -> v128 {
    v128_load(buf.as_ptr().add(y * WIDTH + x) as *const v128)
}

#[inline(always)]
unsafe fn store_px(buf: &mut [RgbaF32; PIXELS], x: usize, y: usize, v: v128) {
    v128_store(buf.as_mut_ptr().add(y * WIDTH + x) as *mut v128, v);
}

/// 5-tap separable Gaussian blur (weights: 1/16, 4/16, 6/16, 4/16, 1/16) in SIMD128.
pub fn gaussian_blur_5x5(
    src: &[RgbaF32; PIXELS],
    tmp: &mut [RgbaF32; PIXELS],
    dst: &mut [RgbaF32; PIXELS],
) {
    let w0 = f32x4_splat(0.0625);
    let w1 = f32x4_splat(0.25);
    let w2 = f32x4_splat(0.375);

    // Horizontal pass
    for y in 0..HEIGHT {
        for x in 0..WIDTH {
            let xi = x as isize;
            let xm2 = clamp_coord(xi - 2, WIDTH);
            let xm1 = clamp_coord(xi - 1, WIDTH);
            let xp1 = clamp_coord(xi + 1, WIDTH);
            let xp2 = clamp_coord(xi + 2, WIDTH);
            unsafe {
                let p0 = f32x4_mul(f32x4_add(load_px(src, xm2, y), load_px(src, xp2, y)), w0);
                let p1 = f32x4_mul(f32x4_add(load_px(src, xm1, y), load_px(src, xp1, y)), w1);
                let p2 = f32x4_mul(load_px(src, x, y), w2);
                store_px(tmp, x, y, f32x4_add(f32x4_add(p0, p1), p2));
            }
        }
    }

    // Vertical pass
    for y in 0..HEIGHT {
        let yi = y as isize;
        let ym2 = clamp_coord(yi - 2, HEIGHT);
        let ym1 = clamp_coord(yi - 1, HEIGHT);
        let yp1 = clamp_coord(yi + 1, HEIGHT);
        let yp2 = clamp_coord(yi + 2, HEIGHT);
        for x in 0..WIDTH {
            unsafe {
                let p0 = f32x4_mul(f32x4_add(load_px(tmp, x, ym2), load_px(tmp, x, yp2)), w0);
                let p1 = f32x4_mul(f32x4_add(load_px(tmp, x, ym1), load_px(tmp, x, yp1)), w1);
                let p2 = f32x4_mul(load_px(tmp, x, y), w2);
                store_px(dst, x, y, f32x4_add(f32x4_add(p0, p1), p2));
            }
        }
    }
}

/// 3x3 edge-preserving bilateral filter using SIMD128 vector arithmetic and rational
/// Gaussian kernel `1 / (1 + d2 * inv_sigma2 + 0.5 * (d2 * inv_sigma2)^2)`.
pub fn bilateral_3x3(src: &[RgbaF32; PIXELS], dst: &mut [RgbaF32; PIXELS]) {
    const SPATIAL: [[f32; 3]; 3] = [
        [0.60653066, 0.77880078, 0.60653066],
        [0.77880078, 1.0,        0.77880078],
        [0.60653066, 0.77880078, 0.60653066],
    ];
    let inv_range_var = 6.0_f32;

    for y in 0..HEIGHT {
        let yi = y as isize;
        for x in 0..WIDTH {
            let xi = x as isize;
            unsafe {
                let center = load_px(src, x, y);
                let mut acc = f32x4_splat(0.0);
                let mut wsum = 0.0_f32;

                for ky in -1isize..=1 {
                    let ny = clamp_coord(yi + ky, HEIGHT);
                    for kx in -1isize..=1 {
                        let nx = clamp_coord(xi + kx, WIDTH);
                        let nb = load_px(src, nx, ny);
                        let diff = f32x4_sub(nb, center);
                        let sq = f32x4_mul(diff, diff);
                        // Sum RGB squared distance (ignore alpha lane 3)
                        let d2 = f32x4_extract_lane::<0>(sq)
                            + f32x4_extract_lane::<1>(sq)
                            + f32x4_extract_lane::<2>(sq);
                        let t = d2 * inv_range_var;
                        let range_w = 1.0 / (1.0 + t + 0.5 * t * t);
                        let w = SPATIAL[(ky + 1) as usize][(kx + 1) as usize] * range_w;
                        acc = f32x4_add(acc, f32x4_mul(nb, f32x4_splat(w)));
                        wsum += w;
                    }
                }

                let inv_w = f32x4_splat(1.0 / wsum);
                store_px(dst, x, y, f32x4_mul(acc, inv_w));
            }
        }
    }
}

/// Compute Rec.709 luminance plane from RGBA f32 buffer using SIMD128.
pub fn compute_luma(src: &[RgbaF32; PIXELS], luma: &mut [f32; PIXELS]) {
    let coeffs = f32x4(0.2126, 0.7152, 0.0722, 0.0);
    for i in 0..PIXELS {
        unsafe {
            let px = v128_load(src.as_ptr().add(i) as *const v128);
            let prod = f32x4_mul(px, coeffs);
            let y = f32x4_extract_lane::<0>(prod)
                + f32x4_extract_lane::<1>(prod)
                + f32x4_extract_lane::<2>(prod);
            luma[i] = y;
        }
    }
}

/// 3x3 Sobel gradient magnitude computed 4 horizontal pixels at a time via SIMD128 f32x4.
pub fn sobel_magnitude_simd(luma: &[f32; PIXELS], grad: &mut [f32; PIXELS]) {
    let v_two = f32x4_splat(2.0);
    let v_zero = f32x4_splat(0.0);

    // Zero border pixels first
    for i in 0..PIXELS {
        grad[i] = 0.0;
    }

    for y in 1..(HEIGHT - 1) {
        let row_prev = (y - 1) * WIDTH;
        let row_curr = y * WIDTH;
        let row_next = (y + 1) * WIDTH;

        // Interior x in [1, WIDTH - 2]; WIDTH=64 so process 4 pixels at a time from x=1..61 (15 chunks) + 2 tail pixels
        let mut x = 1usize;
        while x + 4 <= WIDTH - 1 {
            unsafe {
                let p = luma.as_ptr();
                let tl = v128_load(p.add(row_prev + x - 1) as *const v128);
                let tc = v128_load(p.add(row_prev + x) as *const v128);
                let tr = v128_load(p.add(row_prev + x + 1) as *const v128);

                let ml = v128_load(p.add(row_curr + x - 1) as *const v128);
                let mr = v128_load(p.add(row_curr + x + 1) as *const v128);

                let bl = v128_load(p.add(row_next + x - 1) as *const v128);
                let bc = v128_load(p.add(row_next + x) as *const v128);
                let br = v128_load(p.add(row_next + x + 1) as *const v128);

                // Gx = (tr + 2*mr + br) - (tl + 2*ml + bl)
                let gx_pos = f32x4_add(f32x4_add(tr, br), f32x4_mul(mr, v_two));
                let gx_neg = f32x4_add(f32x4_add(tl, bl), f32x4_mul(ml, v_two));
                let gx = f32x4_sub(gx_pos, gx_neg);

                // Gy = (bl + 2*bc + br) - (tl + 2*tc + tr)
                let gy_pos = f32x4_add(f32x4_add(bl, br), f32x4_mul(bc, v_two));
                let gy_neg = f32x4_add(f32x4_add(tl, tr), f32x4_mul(tc, v_two));
                let gy = f32x4_sub(gy_pos, gy_neg);

                let mag2 = f32x4_max(f32x4_add(f32x4_mul(gx, gx), f32x4_mul(gy, gy)), v_zero);
                let mag = f32x4_sqrt(mag2);
                v128_store(grad.as_mut_ptr().add(row_curr + x) as *mut v128, mag);
            }
            x += 4;
        }

        // Remaining interior columns
        while x < WIDTH - 1 {
            let tl = luma[row_prev + x - 1];
            let tc = luma[row_prev + x];
            let tr = luma[row_prev + x + 1];
            let ml = luma[row_curr + x - 1];
            let mr = luma[row_curr + x + 1];
            let bl = luma[row_next + x - 1];
            let bc = luma[row_next + x];
            let br = luma[row_next + x + 1];
            let gx = (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl);
            let gy = (bl + 2.0 * bc + br) - (tl + 2.0 * tc + tr);
            let v = f32x4_sqrt(f32x4_splat(gx * gx + gy * gy));
            grad[row_curr + x] = f32x4_extract_lane::<0>(v);
            x += 1;
        }
    }
}

/// Edge-enhanced Reinhard tone-map + saturating float-to-int quantization to RGBA8
/// using `i32x4_trunc_sat_f32x4` and SIMD narrowing.
pub fn tonemap_and_pack_rgba8(
    filtered: &[RgbaF32; PIXELS],
    grad: &[f32; PIXELS],
    out_rgba8: &mut [u8; PIXELS * 4],
) {
    let v_one = f32x4_splat(1.0);
    let v_scale = f32x4_splat(255.0);
    let v_zero_i = i32x4_splat(0);
    let v_max_i = i32x4_splat(255);
    let edge_tint = f32x4(0.35, 0.25, 0.45, 0.0);

    for i in 0..PIXELS {
        unsafe {
            let px = v128_load(filtered.as_ptr().add(i) as *const v128);
            let edge = f32x4_mul(f32x4_splat(grad[i]), edge_tint);
            let hdr = f32x4_max(f32x4_add(px, edge), f32x4_splat(0.0));

            // Reinhard tone-mapping: hdr / (1 + hdr)
            let mapped = f32x4_div(hdr, f32x4_add(hdr, v_one));
            // Slight gamma lift via sqrt blend: 0.5 * mapped + 0.5 * sqrt(mapped)
            let lifted = f32x4_mul(
                f32x4_add(mapped, f32x4_sqrt(mapped)),
                f32x4_splat(0.5),
            );
            let scaled = f32x4_mul(lifted, v_scale);

            // Saturating float-to-int conversion (Wasm 2.0 SIMD i32x4.trunc_sat_f32x4_s)
            let qi = i32x4_trunc_sat_f32x4(scaled);
            let clamped = i32x4_min(i32x4_max(qi, v_zero_i), v_max_i);

            let base = i * 4;
            out_rgba8[base] = i32x4_extract_lane::<0>(clamped) as u8;
            out_rgba8[base + 1] = i32x4_extract_lane::<1>(clamped) as u8;
            out_rgba8[base + 2] = i32x4_extract_lane::<2>(clamped) as u8;
            out_rgba8[base + 3] = 255;
        }
    }
}
