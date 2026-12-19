//! Relaxed-SIMD (`core::arch::wasm32`) accelerated bytecode classifier and
//! structural digest mixer.
//!
//! All relaxed-SIMD operands are strictly bounded into platform-invariant
//! ranges (swizzle indices in `0..16`, exact `0x00`/`0xFF` masks for
//! `laneselect`, `0..63` inputs for `i7x16` dot products, and small exact
//! integer floats for `f32x4.relaxed_madd`) so V8 and Wasmtime produce 100%
//! bit-identical results on every CPU architecture.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Fingerprint a Wasm binary module's opcode & structural byte distribution
/// using Wasm 3.0 relaxed-SIMD instructions.
pub fn relaxed_simd_fingerprint(bytes: &[u8]) -> u64 {
    #[cfg(target_arch = "wasm32")]
    unsafe {
        // 16-entry opcode class LUT: maps low nibble -> structural weight in [1..15]
        let lut = i8x16(1, 3, 5, 7, 2, 4, 6, 8, 9, 11, 13, 15, 10, 12, 14, 7);
        let mask15 = i8x16_splat(0x0F);
        let mask63 = i8x16_splat(0x3F);
        let thresh = i8x16_splat(0x20);

        let mut dot_acc = i32x4_splat(0x1357_2468_u32 as i32);
        let mut fma_acc = f32x4_splat(0.0);
        let mut exact_fold: i32 = 0;

        let chunks = bytes.chunks_exact(16);
        let rem = chunks.remainder();
        let mut chunk_idx: u32 = 0;

        for ch in chunks {
            let v = v128_load(ch.as_ptr() as *const v128);
            // Bound indices strictly to [0..15] for deterministic i8x16_relaxed_swizzle
            let lo_nib = v128_and(v, mask15);
            let hi_nib = v128_and(u8x16_shr(v, 4), mask15);

            let w_lo = i8x16_relaxed_swizzle(lut, lo_nib);
            let w_hi = i8x16_relaxed_swizzle(lut, hi_nib);

            // Exact 0x00 / 0xFF lane mask for deterministic i8x16_relaxed_laneselect
            let v_low6 = v128_and(v, mask63);
            let mask = i8x16_gt(v_low6, thresh);
            let chosen = i8x16_relaxed_laneselect(w_hi, w_lo, mask);

            // Both `chosen` ([1..15]) and `v_low6` ([0..63]) are strictly positive 7-bit ints
            dot_acc = i32x4_relaxed_dot_i8x16_i7x16_add(chosen, v_low6, dot_acc);

            // Exact small-integer f32x4 relaxed FMA (products <= 15*15 = 225, flushed every 8 chunks)
            let a_i32 = i32x4(
                i8x16_extract_lane::<0>(w_lo) as i32,
                i8x16_extract_lane::<4>(w_lo) as i32,
                i8x16_extract_lane::<8>(w_lo) as i32,
                i8x16_extract_lane::<12>(w_lo) as i32,
            );
            let b_i32 = i32x4(
                i8x16_extract_lane::<1>(w_hi) as i32,
                i8x16_extract_lane::<5>(w_hi) as i32,
                i8x16_extract_lane::<9>(w_hi) as i32,
                i8x16_extract_lane::<13>(w_hi) as i32,
            );
            fma_acc = f32x4_relaxed_madd(
                f32x4_convert_i32x4(a_i32),
                f32x4_convert_i32x4(b_i32),
                fma_acc,
            );

            chunk_idx = chunk_idx.wrapping_add(1);
            if (chunk_idx & 7) == 0 {
                let tr = i32x4_relaxed_trunc_f32x4(fma_acc);
                exact_fold = exact_fold.wrapping_add(
                    i32x4_extract_lane::<0>(tr)
                        .wrapping_add(i32x4_extract_lane::<1>(tr))
                        .wrapping_add(i32x4_extract_lane::<2>(tr))
                        .wrapping_add(i32x4_extract_lane::<3>(tr)),
                );
                fma_acc = f32x4_splat(0.0);
            }
        }

        let tr = i32x4_relaxed_trunc_f32x4(fma_acc);
        exact_fold = exact_fold.wrapping_add(
            i32x4_extract_lane::<0>(tr)
                .wrapping_add(i32x4_extract_lane::<1>(tr))
                .wrapping_add(i32x4_extract_lane::<2>(tr))
                .wrapping_add(i32x4_extract_lane::<3>(tr)),
        );

        let l0 = i32x4_extract_lane::<0>(dot_acc) as u32 as u64;
        let l1 = i32x4_extract_lane::<1>(dot_acc) as u32 as u64;
        let l2 = i32x4_extract_lane::<2>(dot_acc) as u32 as u64;
        let l3 = i32x4_extract_lane::<3>(dot_acc) as u32 as u64;

        let mut h = ((l0 ^ (l2 << 13)) << 32) | (l1 ^ (l3 << 7));
        h ^= (exact_fold as u32 as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
        for &b in rem {
            h = h.wrapping_mul(0x1000_0000_01B3) ^ (b as u64);
        }
        h ^ (bytes.len() as u64)
    }

    #[cfg(not(target_arch = "wasm32"))]
    {
        xxhash_rust::xxh64::xxh64(bytes, 0x1357_2468)
    }
}
