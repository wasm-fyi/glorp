use core::arch::wasm32::*;
use crate::scene::{GBuffer, IMG_H, IMG_W, PIXELS};

const B3_KERNEL: [f32; 5] = [1.0 / 16.0, 1.0 / 4.0, 3.0 / 8.0, 1.0 / 4.0, 1.0 / 16.0];

#[inline]
fn fast_exp_neg(x: f32) -> f32 {
    // Fast deterministic rational approximation for exp(-x), x >= 0
    if x >= 24.0 {
        return 0.0;
    }
    let t = 1.0 + x * (1.0 / 16.0);
    let t2 = t * t;
    let t4 = t2 * t2;
    let t8 = t4 * t4;
    let t16 = t8 * t8;
    1.0 / t16
}

#[inline]
fn luminance(c: [f32; 4]) -> f32 {
    0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
}

#[inline]
fn pow64(x: f32) -> f32 {
    let x2 = x * x;
    let x4 = x2 * x2;
    let x8 = x4 * x4;
    let x16 = x8 * x8;
    let x32 = x16 * x16;
    x32 * x32
}

#[inline]
unsafe fn simd_dot3(a: &[f32; 4], b: &[f32; 4]) -> f32 {
    let va = v128_load(a.as_ptr() as *const v128);
    let vb = v128_load(b.as_ptr() as *const v128);
    let p = f32x4_mul(va, vb);
    f32x4_extract_lane::<0>(p) + f32x4_extract_lane::<1>(p) + f32x4_extract_lane::<2>(p)
}

#[inline]
unsafe fn simd_dist2_3(a: &[f32; 4], b: &[f32; 4]) -> f32 {
    let va = v128_load(a.as_ptr() as *const v128);
    let vb = v128_load(b.as_ptr() as *const v128);
    let d = f32x4_sub(va, vb);
    let sq = f32x4_mul(d, d);
    f32x4_extract_lane::<0>(sq) + f32x4_extract_lane::<1>(sq) + f32x4_extract_lane::<2>(sq)
}

fn filter_3x3_variance(var_in: &[f32; PIXELS], var_out: &mut [f32; PIXELS]) {
    const G3: [f32; 3] = [0.25, 0.5, 0.25];
    for y in 0..IMG_H {
        for x in 0..IMG_W {
            let mut sum = 0.0_f32;
            for dy in -1_isize..=1 {
                let sy = (y as isize + dy).clamp(0, IMG_H as isize - 1) as usize;
                let wy = G3[(dy + 1) as usize];
                for dx in -1_isize..=1 {
                    let sx = (x as isize + dx).clamp(0, IMG_W as isize - 1) as usize;
                    let w = wy * G3[(dx + 1) as usize];
                    sum += w * var_in[sy * IMG_W + sx];
                }
            }
            var_out[y * IMG_W + x] = sum;
        }
    }
}

pub fn run_atrous_5_passes(
    gb: &GBuffer,
    buf_a: &mut [[f32; 4]; PIXELS],
    buf_b: &mut [[f32; 4]; PIXELS],
    var_a: &mut [f32; PIXELS],
    var_b: &mut [f32; PIXELS],
    var_blur: &mut [f32; PIXELS],
) {
    buf_a.copy_from_slice(&gb.noisy);
    var_a.copy_from_slice(&gb.variance);

    let sigma_a = 0.08_f32;
    let sigma_z = 2.0_f32;
    let sigma_l = 3.2_f32;

    for iter in 0..5_usize {
        let step = 1_isize << iter;
        let (src_c, dst_c, src_v, dst_v) = if (iter & 1) == 0 {
            (&*buf_a, &mut *buf_b, &*var_a, &mut *var_b)
        } else {
            (&*buf_b, &mut *buf_a, &*var_b, &mut *var_a)
        };

        filter_3x3_variance(src_v, var_blur);

        for y in 0..IMG_H {
            for x in 0..IMG_W {
                let idx_p = y * IMG_W + x;
                let g_p = &gb.guide[idx_p];
                let c_p = src_c[idx_p];
                let lum_p = luminance(c_p);
                let lum_denom = sigma_l * f32x4_extract_lane::<0>(f32x4_sqrt(f32x4_splat(var_blur[idx_p] + 1.0e-5))) + 1.0e-3;

                let mut acc_c = f32x4_splat(0.0);
                let mut sum_w = 0.0_f32;
                let mut sum_w2_v = 0.0_f32;

                for ky in 0..5_usize {
                    let oy = (ky as isize - 2) * step;
                    let sy = y as isize + oy;
                    if sy < 0 || sy >= IMG_H as isize {
                        continue;
                    }
                    let wy_k = B3_KERNEL[ky];
                    let sy_u = sy as usize;

                    for kx in 0..5_usize {
                        let ox = (kx as isize - 2) * step;
                        let sx = x as isize + ox;
                        if sx < 0 || sx >= IMG_W as isize {
                            continue;
                        }
                        let idx_q = sy_u * IMG_W + sx as usize;
                        let g_q = &gb.guide[idx_q];
                        let c_q = src_c[idx_q];

                        let k_w = wy_k * B3_KERNEL[kx];

                        // Edge-stopping weights: normal + depth + albedo + luminance variance
                        let ndot = unsafe { simd_dot3(&g_p.normal, &g_q.normal) }.max(0.0);
                        let w_n = pow64(ndot);

                        let d_alb = unsafe { simd_dist2_3(&g_p.albedo, &g_q.albedo) };
                        let w_a = fast_exp_neg(d_alb / sigma_a);

                        let dz = (g_p.depth - g_q.depth).abs();
                        let gz_proj = (g_p.grad_z_x * ox as f32 + g_p.grad_z_y * oy as f32).abs();
                        let w_z = fast_exp_neg(dz / (sigma_z * gz_proj + 0.025));

                        let dlum = (lum_p - luminance(c_q)).abs();
                        let w_l = fast_exp_neg(dlum / lum_denom);

                        let w = k_w * w_n * w_a * w_z * w_l;
                        if w > 1.0e-7 {
                            let vc = unsafe { v128_load(c_q.as_ptr() as *const v128) };
                            acc_c = f32x4_add(acc_c, f32x4_mul(vc, f32x4_splat(w)));
                            sum_w += w;
                            sum_w2_v += w * w * src_v[idx_q];
                        }
                    }
                }

                if sum_w > 1.0e-7 {
                    let inv_w = 1.0 / sum_w;
                    let norm_c = f32x4_mul(acc_c, f32x4_splat(inv_w));
                    unsafe { v128_store(dst_c[idx_p].as_mut_ptr() as *mut v128, norm_c) };
                    dst_v[idx_p] = sum_w2_v * inv_w * inv_w;
                } else {
                    dst_c[idx_p] = c_p;
                    dst_v[idx_p] = src_v[idx_p];
                }
            }
        }
    }
}
