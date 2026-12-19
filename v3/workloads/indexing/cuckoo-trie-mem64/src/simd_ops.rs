#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Longest common prefix of two byte slices using 16-byte Wasm SIMD / relaxed-SIMD.
#[inline]
pub fn simd_lcp(a: &[u8], b: &[u8]) -> usize {
    let min_len = a.len().min(b.len());
    let mut i = 0usize;

    #[cfg(target_arch = "wasm32")]
    {
        while i + 16 <= min_len {
            let va = unsafe { v128_load(a.as_ptr().add(i) as *const v128) };
            let vb = unsafe { v128_load(b.as_ptr().add(i) as *const v128) };
            let eq = u8x16_eq(va, vb);
            let mask = i8x16_bitmask(eq) as u32;
            if mask != 0xFFFF {
                let diff_bits = (!mask) & 0xFFFF;
                return i + (diff_bits.trailing_zeros() as usize);
            }
            i += 16;
        }
    }

    while i < min_len && a[i] == b[i] {
        i += 1;
    }
    i
}

/// Mix a slice of 64-bit trie hashes / leaf checksums using Wasm 3.0 relaxed-SIMD.
pub fn simd_relaxed_digest(words: &[u64]) -> u64 {
    #[cfg(target_arch = "wasm32")]
    {
        let swizzle_idx = i8x16(3, 2, 1, 0, 7, 6, 5, 4, 11, 10, 9, 8, 15, 14, 13, 12);
        let mut acc = i32x4_splat(0x243F_6A88u32 as i32);
        let salt = i32x4_splat(0x9E37_79B9u32 as i32);
        let mut i = 0usize;
        while i + 2 <= words.len() {
            let lo = words[i];
            let hi = words[i + 1];
            let v = i64x2(lo as i64, hi as i64);
            let sw = i8x16_relaxed_swizzle(v, swizzle_idx);
            let mask = i32x4_gt(v, acc);
            let sel = i32x4_relaxed_laneselect(sw, v, mask);
            acc = v128_xor(i32x4_add(acc, sel), i32x4_shl(acc, 7));
            acc = i32x4_add(acc, salt);
            i += 2;
        }
        let mut h = (i32x4_extract_lane::<0>(acc) as u32 as u64)
            | ((i32x4_extract_lane::<1>(acc) as u32 as u64) << 32);
        h ^= (i32x4_extract_lane::<2>(acc) as u32 as u64)
            | ((i32x4_extract_lane::<3>(acc) as u32 as u64) << 32);
        if i < words.len() {
            h = h.wrapping_mul(1099511628211) ^ words[i];
        }
        h
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut h = 14695981039346656037u64;
        for &w in words {
            h = (h ^ w).wrapping_mul(1099511628211);
        }
        h
    }
}
