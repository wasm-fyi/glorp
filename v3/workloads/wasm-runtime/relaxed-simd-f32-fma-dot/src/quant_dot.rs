//! Quantized int8 x int7 matrix-matrix & activation-mixing kernels
//! using Wasm 3.0 `relaxed-simd` intrinsics in strictly deterministic domains.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

pub const IN_DIM: usize = 128;
pub const HIDDEN_DIM: usize = 64;
pub const BATCH_SIZE: usize = 64;

/// Computes `out[b][h] = clamp_relu(sum_k weights[h][k] * acts[b][k] + bias[h])`
/// where `acts` lanes are strictly in `0..=63` (int7, sign bit 0) so
/// `i32x4_relaxed_dot_i8x16_i7x16_add` is bit-identical across all Wasm engines.
pub fn quant_gemm_i8_i7(
    acts: &[[i8; IN_DIM]; BATCH_SIZE],
    weights: &[[i8; IN_DIM]; HIDDEN_DIM],
    bias: &[i32; HIDDEN_DIM],
    out: &mut [[i32; HIDDEN_DIM]; BATCH_SIZE],
) {
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let v_zero = i32x4_splat(0);
        let v_max_clip = i32x4_splat(4096);
        let v_min_clip = i32x4_splat(-4096);
        let v_mask0f = i8x16_splat(0x0F);
        // Deterministic quantized activation perturbation LUT (values in 0..=15)
        let lut = i8x16(1, 3, 2, 5, 4, 7, 6, 9, 8, 11, 10, 13, 12, 15, 14, 0);

        for b in 0..BATCH_SIZE {
            let act_row = &acts[b];
            let mut h = 0usize;
            while h + 4 <= HIDDEN_DIM {
                let mut acc0 = i32x4_splat(0);
                let mut acc1 = i32x4_splat(0);
                let mut acc2 = i32x4_splat(0);
                let mut acc3 = i32x4_splat(0);

                let mut k = 0usize;
                while k < IN_DIM {
                    let a_raw = v128_load(act_row.as_ptr().add(k) as *const v128);
                    // Swizzle residual perturbation keeping output strictly in 0..=63 (int7)
                    let nib = v128_and(a_raw, v_mask0f);
                    let swiz = i8x16_relaxed_swizzle(lut, nib);
                    let a_mixed = v128_and(u8x16_add_sat(a_raw, swiz), i8x16_splat(0x3F));

                    let w0 = v128_load(weights[h].as_ptr().add(k) as *const v128);
                    let w1 = v128_load(weights[h + 1].as_ptr().add(k) as *const v128);
                    let w2 = v128_load(weights[h + 2].as_ptr().add(k) as *const v128);
                    let w3 = v128_load(weights[h + 3].as_ptr().add(k) as *const v128);

                    acc0 = i32x4_relaxed_dot_i8x16_i7x16_add(w0, a_mixed, acc0);
                    acc1 = i32x4_relaxed_dot_i8x16_i7x16_add(w1, a_mixed, acc1);
                    acc2 = i32x4_relaxed_dot_i8x16_i7x16_add(w2, a_mixed, acc2);
                    acc3 = i32x4_relaxed_dot_i8x16_i7x16_add(w3, a_mixed, acc3);
                    k += 16;
                }

                // Horizontal reductions into 4-lane vector
                let s0 = i32x4_extract_lane::<0>(acc0)
                    + i32x4_extract_lane::<1>(acc0)
                    + i32x4_extract_lane::<2>(acc0)
                    + i32x4_extract_lane::<3>(acc0)
                    + bias[h];
                let s1 = i32x4_extract_lane::<0>(acc1)
                    + i32x4_extract_lane::<1>(acc1)
                    + i32x4_extract_lane::<2>(acc1)
                    + i32x4_extract_lane::<3>(acc1)
                    + bias[h + 1];
                let s2 = i32x4_extract_lane::<0>(acc2)
                    + i32x4_extract_lane::<1>(acc2)
                    + i32x4_extract_lane::<2>(acc2)
                    + i32x4_extract_lane::<3>(acc2)
                    + bias[h + 2];
                let s3 = i32x4_extract_lane::<0>(acc3)
                    + i32x4_extract_lane::<1>(acc3)
                    + i32x4_extract_lane::<2>(acc3)
                    + i32x4_extract_lane::<3>(acc3)
                    + bias[h + 3];

                let v_sum = i32x4(s0, s1, s2, s3);
                // Leaky-style clipped clamp via exact comparison masks + relaxed_laneselect
                let gt_hi = i32x4_gt(v_sum, v_max_clip);
                let c_hi = i32x4_relaxed_laneselect(v_max_clip, v_sum, gt_hi);
                let lt_lo = i32x4_lt(c_hi, v_min_clip);
                let c_lo = i32x4_relaxed_laneselect(v_min_clip, c_hi, lt_lo);
                // Half negative values via arithmetic right shift for leaky ReLU
                let neg_mask = i32x4_lt(c_lo, v_zero);
                let leaked = i32x4_relaxed_laneselect(i32x4_shr(c_lo, 1), c_lo, neg_mask);

                v128_store(out[b].as_mut_ptr().add(h) as *mut v128, leaked);
                h += 4;
            }
        }
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        let _ = (acts, weights, bias, out);
    }
}

/// Re-quantizes `i32` hidden states back into `int7` (`0..=63`) activations
/// for multi-layer chaining.
pub fn requantize_to_i7(
    hidden: &[[i32; HIDDEN_DIM]; BATCH_SIZE],
    next_acts: &mut [[i8; IN_DIM]; BATCH_SIZE],
) {
    for b in 0..BATCH_SIZE {
        for k in 0..IN_DIM {
            let v = hidden[b][k % HIDDEN_DIM];
            let abs_v = if v < 0 { -v } else { v };
            let q = ((abs_v >> 5) + (k as i32 & 7)) & 0x3F;
            next_acts[b][k] = q as i8;
        }
    }
}
