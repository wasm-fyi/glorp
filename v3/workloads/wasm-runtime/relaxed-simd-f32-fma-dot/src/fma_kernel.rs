//! Exact-mantissa `f32x4` FMA filter bank & `glam::Vec4` Hadamard projection.
//!
//! Every float input and weight is a small dyadic rational (multiples of 0.25 or 0.5)
//! whose partial products and accumulated sums over 16 taps fit strictly inside
//! IEEE-754 binary32's 24-bit significand with zero rounding, guaranteeing
//! bit-exact equality between fused FMA (`f32x4_relaxed_madd` / `nmadd`) and
//! unfused `a * b + c` across all engines and architectures.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;
use glam::{Mat4, Vec4};

use crate::quant_dot::{BATCH_SIZE, HIDDEN_DIM};

pub const FMA_OUT_DIM: usize = 32;

/// Projects quantized `HIDDEN_DIM` (`64`) integer features to `FMA_OUT_DIM` (`32`)
/// exact-mantissa `f32` channels using `f32x4_relaxed_madd` / `f32x4_relaxed_nmadd`,
/// clamps via `f32x4_relaxed_min` / `max` on non-zero bounds, and converts to `i32`
/// via `i32x4_relaxed_trunc_f32x4`.
pub fn exact_fma_project(
    hidden: &[[i32; HIDDEN_DIM]; BATCH_SIZE],
    fweights: &[[f32; HIDDEN_DIM]; FMA_OUT_DIM],
    fbias: &[f32; FMA_OUT_DIM],
    logits_out: &mut [[i32; FMA_OUT_DIM]; BATCH_SIZE],
) {
    // Orthogonal-like integer Hadamard 4x4 matrix (exact entries in {-1, 1})
    let hadamard = Mat4::from_cols_array(&[
        1.0, 1.0, 1.0, 1.0,
        1.0, -1.0, 1.0, -1.0,
        1.0, 1.0, -1.0, -1.0,
        1.0, -1.0, -1.0, 1.0,
    ]);

    #[cfg(target_arch = "wasm32")]
    unsafe {
        // Strictly non-zero clamping bounds (avoids +/-0.0 ambiguity in relaxed_min/max)
        let v_hi = f32x4_splat(16384.0);
        let v_lo = f32x4_splat(-16384.0);

        for b in 0..BATCH_SIZE {
            // Convert 64 integer activations to exact bounded dyadic f32 in [-128.0, 128.0] (step 0.5)
            let mut x_f32 = [0.0f32; HIDDEN_DIM];
            for i in 0..HIDDEN_DIM {
                // Clamp to [-256, 256] then multiply by 0.5 -> exact 1 fractional bit
                let clamped = hidden[b][i].clamp(-256, 256);
                x_f32[i] = (clamped as f32) * 0.5;
            }

            let mut out_c = 0usize;
            while out_c + 4 <= FMA_OUT_DIM {
                // Evaluate 4 output channels across 16-tap blocks (4 x 4 lanes)
                let mut acc0 = f32x4_splat(0.0);
                let mut acc1 = f32x4_splat(0.0);
                let mut acc2 = f32x4_splat(0.0);
                let mut acc3 = f32x4_splat(0.0);

                // Split 64 elements into 4 blocks of 16 (4 x f32x4 each).
                // Alternate madd and nmadd symmetrically so both instructions are exercised
                // while all partial sums remain exact in binary32.
                let mut k = 0usize;
                while k < HIDDEN_DIM {
                    let vx = v128_load(x_f32.as_ptr().add(k) as *const v128);
                    let w0 = v128_load(fweights[out_c].as_ptr().add(k) as *const v128);
                    let w1 = v128_load(fweights[out_c + 1].as_ptr().add(k) as *const v128);
                    let w2 = v128_load(fweights[out_c + 2].as_ptr().add(k) as *const v128);
                    let w3 = v128_load(fweights[out_c + 3].as_ptr().add(k) as *const v128);

                    if (k & 4) == 0 {
                        acc0 = f32x4_relaxed_madd(vx, w0, acc0);
                        acc1 = f32x4_relaxed_madd(vx, w1, acc1);
                        acc2 = f32x4_relaxed_madd(vx, w2, acc2);
                        acc3 = f32x4_relaxed_madd(vx, w3, acc3);
                    } else {
                        acc0 = f32x4_relaxed_nmadd(vx, w0, acc0);
                        acc1 = f32x4_relaxed_nmadd(vx, w1, acc1);
                        acc2 = f32x4_relaxed_nmadd(vx, w2, acc2);
                        acc3 = f32x4_relaxed_nmadd(vx, w3, acc3);
                    }
                    k += 4;
                }

                // Exact horizontal sum (all values have <= 3 fractional bits and magnitude <= 16384)
                let s0 = f32x4_extract_lane::<0>(acc0)
                    + f32x4_extract_lane::<1>(acc0)
                    + f32x4_extract_lane::<2>(acc0)
                    + f32x4_extract_lane::<3>(acc0)
                    + fbias[out_c];
                let s1 = f32x4_extract_lane::<0>(acc1)
                    + f32x4_extract_lane::<1>(acc1)
                    + f32x4_extract_lane::<2>(acc1)
                    + f32x4_extract_lane::<3>(acc1)
                    + fbias[out_c + 1];
                let s2 = f32x4_extract_lane::<0>(acc2)
                    + f32x4_extract_lane::<1>(acc2)
                    + f32x4_extract_lane::<2>(acc2)
                    + f32x4_extract_lane::<3>(acc2)
                    + fbias[out_c + 2];
                let s3 = f32x4_extract_lane::<0>(acc3)
                    + f32x4_extract_lane::<1>(acc3)
                    + f32x4_extract_lane::<2>(acc3)
                    + f32x4_extract_lane::<3>(acc3)
                    + fbias[out_c + 3];

                // Apply exact Hadamard rotation via glam::Mat4 * Vec4
                let rot = hadamard * Vec4::new(s0, s1, s2, s3);
                // Scale by 4.0 so fractional 0.25 increments become exact integers before trunc
                let v_scaled = f32x4_mul(
                    f32x4(rot.x, rot.y, rot.z, rot.w),
                    f32x4_splat(4.0),
                );
                let v_clamped = f32x4_relaxed_max(f32x4_relaxed_min(v_scaled, v_hi), v_lo);
                // Normalize any -0.0 to +0.0 before relaxed trunc
                let v_norm = f32x4_add(v_clamped, f32x4_splat(0.0));
                let v_int = i32x4_relaxed_trunc_f32x4(v_norm);

                v128_store(logits_out[b].as_mut_ptr().add(out_c) as *mut v128, v_int);
                out_c += 4;
            }
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        let _ = (hidden, fweights, fbias, hadamard, logits_out);
    }
}
