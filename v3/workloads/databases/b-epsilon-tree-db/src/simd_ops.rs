//! Wasm 3.0 SIMD128 + Relaxed-SIMD helpers for pivot lookup & page integrity.
//!
//! All relaxed-SIMD ops are invoked strictly in deterministic domains:
//! - all-0 / all-1 masks from comparison ops for `i64x2_relaxed_laneselect`
//! - indices masked to 0..15 for `i8x16_relaxed_swizzle`
//! - i7x16 weights in 0..127 for `i32x4_relaxed_dot_i8x16_i7x16_add`

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Count how many sorted `pivots` are `<= key`, giving the child slot index `0..=pivots.len()`.
#[inline]
pub fn find_child_slot_simd(pivots: &[u64], key: u64) -> usize {
    let n = pivots.len();
    #[cfg(target_arch = "wasm32")]
    unsafe {
        // Unsigned u64 comparison via bias flip (key ^ 0x8000_0000_0000_0000) into signed i64x2
        let bias = 0x8000_0000_0000_0000u64 as i64;
        let v_key = i64x2_splat((key as i64) ^ bias);
        let v_bias = i64x2_splat(bias);
        let v_one = i64x2_splat(1);
        let v_zero = i64x2_splat(0);
        let mut acc = i64x2_splat(0);
        let mut i = 0usize;
        while i + 2 <= n {
            let vp = v128_load(pivots.as_ptr().add(i) as *const v128);
            let vp_signed = v128_xor(vp, v_bias);
            // pivot <= key  <=>  !(pivot > key)  <=>  key >= pivot
            let gt_mask = i64x2_gt(vp_signed, v_key);
            let inc = i64x2_relaxed_laneselect(v_zero, v_one, gt_mask);
            acc = i64x2_add(acc, inc);
            i += 2;
        }
        let mut cnt = (i64x2_extract_lane::<0>(acc) + i64x2_extract_lane::<1>(acc)) as usize;
        if i < n && pivots[i] <= key {
            cnt += 1;
        }
        cnt
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        pivots.partition_point(|&p| p <= key)
    }
}

/// Relaxed-SIMD digest over serialized 16-byte aligned page payload bytes.
pub fn page_digest_relaxed_simd(bytes: &[u8]) -> u32 {
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let lut = i8x16(5, 11, 17, 23, 31, 37, 43, 53, 59, 67, 73, 83, 89, 97, 107, 113);
        let weights = i8x16(3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59);
        let mask0f = i8x16_splat(0x0F);
        let mut acc = i32x4_splat(0x1357_2468);
        let mut i = 0usize;
        while i + 16 <= bytes.len() {
            let chunk = v128_load(bytes.as_ptr().add(i) as *const v128);
            let lo_nib = v128_and(chunk, mask0f);
            let hi_nib = v128_and(u8x16_shr(chunk, 4), mask0f);
            let s_lo = i8x16_relaxed_swizzle(lut, lo_nib);
            let s_hi = i8x16_relaxed_swizzle(lut, hi_nib);
            let mixed = i8x16_add(s_lo, s_hi);
            acc = i32x4_relaxed_dot_i8x16_i7x16_add(mixed, weights, acc);
            i += 16;
        }
        let mut h = (i32x4_extract_lane::<0>(acc) as u32)
            .wrapping_add((i32x4_extract_lane::<1>(acc) as u32).wrapping_mul(3))
            .wrapping_add((i32x4_extract_lane::<2>(acc) as u32).wrapping_mul(7))
            .wrapping_add((i32x4_extract_lane::<3>(acc) as u32).wrapping_mul(13));
        while i < bytes.len() {
            h = h.wrapping_mul(16777619) ^ (bytes[i] as u32);
            i += 1;
        }
        h
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut h = 0x1357_2468u32;
        for &b in bytes {
            h = h.wrapping_mul(16777619) ^ (b as u32);
        }
        h
    }
}
