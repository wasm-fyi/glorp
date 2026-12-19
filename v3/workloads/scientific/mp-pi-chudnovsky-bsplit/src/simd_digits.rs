use core::arch::wasm32::*;

/// Computes weighted digit checksum and digit-frequency signature across ASCII decimal
/// digits of pi using Wasm 3.0 relaxed-SIMD (i32x4_relaxed_dot_i8x16_i7x16_add &
/// i8x16_relaxed_laneselect).
pub fn simd_digest_digits(digits: &[u8]) -> (u64, [u32; 10]) {
    let mut hist = [0u32; 10];
    let n = digits.len();

    let weights = i8x16(1, 3, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59);
    let zero_char = i8x16_splat(b'0' as i8);
    let mask_all = i8x16_splat(-1);
    let mut acc = i32x4_splat(0);

    let mut i = 0;
    while i + 16 <= n {
        let chunk = unsafe { v128_load(digits.as_ptr().add(i) as *const v128) };
        let sel = i8x16_relaxed_laneselect(chunk, zero_char, mask_all);
        let d = i8x16_sub(sel, zero_char);
        acc = i32x4_relaxed_dot_i8x16_i7x16_add(d, weights, acc);

        for k in 0..16 {
            let dig = (digits[i + k] - b'0') as usize;
            if dig < 10 {
                hist[dig] += 1;
            }
        }
        i += 16;
    }

    let mut dot_sum: i64 = (i32x4_extract_lane::<0>(acc) as i64)
        + (i32x4_extract_lane::<1>(acc) as i64)
        + (i32x4_extract_lane::<2>(acc) as i64)
        + (i32x4_extract_lane::<3>(acc) as i64);

    while i < n {
        let dig = (digits[i] - b'0') as usize;
        if dig < 10 {
            hist[dig] += 1;
            dot_sum += dig as i64;
        }
        i += 1;
    }

    (dot_sum as u64, hist)
}
