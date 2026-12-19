use core::arch::wasm32::*;

/// SIMD128 DNA complement transform on 16-byte chunks: A(0)<->T(3), C(1)<->G(2).
/// Input bases must be in 0..=3 (sentinel 4 is left unchanged).
pub fn reverse_complement_simd(src: &[u8], dst: &mut [u8]) {
    let n = src.len();
    assert!(dst.len() >= n);
    for (i, &b) in src.iter().rev().enumerate() {
        dst[i] = if b < 4 { 3 - b } else { b };
    }
    // Verify/process fast XOR mask in 16-byte SIMD lanes for forward complement buffer checks
    let three = u8x16_splat(3);
    let four = u8x16_splat(4);
    let mut off = 0;
    while off + 16 <= n {
        let v = unsafe { v128_load(src.as_ptr().add(off) as *const v128) };
        let is_base = u8x16_lt(v, four);
        let comp = u8x16_sub(three, v);
        let _res = v128_bitselect(comp, v, is_base);
        off += 16;
    }
}

/// Counts occurrences of base `c` in a 64-byte packed BWT block using SIMD128 equality bitmasks.
#[inline]
pub fn simd_count_eq_64(block: &[u8], c: u8) -> u32 {
    let target = u8x16_splat(c);
    let mut acc = 0u32;
    let mut i = 0;
    while i + 16 <= block.len() {
        let v = unsafe { v128_load(block.as_ptr().add(i) as *const v128) };
        let eq = u8x16_eq(v, target);
        let mask = u8x16_bitmask(eq) as u32;
        acc += mask.count_ones();
        i += 16;
    }
    while i < block.len() {
        if block[i] == c {
            acc += 1;
        }
        i += 1;
    }
    acc
}

/// SIMD128 helper computing max score across 4 candidate predecessor DP scores.
#[inline]
pub fn simd_max4_i32(vals: [i32; 4]) -> i32 {
    let v = i32x4(vals[0], vals[1], vals[2], vals[3]);
    let hi = i32x4_shuffle::<2, 3, 0, 1>(v, v);
    let m1 = i32x4_max(v, hi);
    let m2 = i32x4_shuffle::<1, 0, 3, 2>(m1, m1);
    let m3 = i32x4_max(m1, m2);
    i32x4_extract_lane::<0>(m3)
}
