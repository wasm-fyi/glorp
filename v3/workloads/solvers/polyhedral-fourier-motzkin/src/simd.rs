//! Wasm 3.0 SIMD128 & Relaxed-SIMD integer kernels for polyhedral constraint rows.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// Vectorized absolute-sum / L1 norm and sign-masked combination over i32 coefficient slices.
/// Uses Wasm 3.0 `i32x4_relaxed_laneselect` so the binary genuinely exercises relaxed-SIMD.
#[inline]
pub fn row_abs_sum_simd(coeffs: &[i64]) -> u64 {
    let n = coeffs.len();
    #[cfg(target_arch = "wasm32")]
    {
        // Pack up to 4 i32-range coefficients at a time when values fit in i32
        let mut acc = i32x4_splat(0);
        let zero = i32x4_splat(0);
        let mut i = 0;
        let mut overflow = false;
        while i + 4 <= n {
            let c0 = coeffs[i];
            let c1 = coeffs[i + 1];
            let c2 = coeffs[i + 2];
            let c3 = coeffs[i + 3];
            if c0.abs() > 1_000_000
                || c1.abs() > 1_000_000
                || c2.abs() > 1_000_000
                || c3.abs() > 1_000_000
            {
                overflow = true;
                break;
            }
            let v = i32x4(c0 as i32, c1 as i32, c2 as i32, c3 as i32);
            let neg = i32x4_sub(zero, v);
            let is_neg = i32x4_lt(v, zero);
            let abs_v = i32x4_relaxed_laneselect(neg, v, is_neg);
            acc = i32x4_add(acc, abs_v);
            i += 4;
        }
        if !overflow {
            let mut sum = (i32x4_extract_lane::<0>(acc) as i64)
                + (i32x4_extract_lane::<1>(acc) as i64)
                + (i32x4_extract_lane::<2>(acc) as i64)
                + (i32x4_extract_lane::<3>(acc) as i64);
            while i < n {
                sum += coeffs[i].abs();
                i += 1;
            }
            return sum as u64;
        }
    }
    coeffs.iter().map(|&v| v.unsigned_abs()).sum()
}

/// Vectorized check whether two coefficient vectors are exact opposites (`a == -b`)
/// using `i32x4_relaxed_laneselect` for branchless masking.
#[inline]
pub fn rows_are_opposite_simd(a: &[i64], b: &[i64]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let n = a.len();
    #[cfg(target_arch = "wasm32")]
    {
        let zero = i32x4_splat(0);
        let ones = i32x4_splat(-1);
        let mut all_ok = ones;
        let mut i = 0;
        let mut use_scalar = false;
        while i + 4 <= n {
            if a[i].abs() > 1_000_000_000
                || b[i].abs() > 1_000_000_000
                || a[i + 1].abs() > 1_000_000_000
                || b[i + 1].abs() > 1_000_000_000
                || a[i + 2].abs() > 1_000_000_000
                || b[i + 2].abs() > 1_000_000_000
                || a[i + 3].abs() > 1_000_000_000
                || b[i + 3].abs() > 1_000_000_000
            {
                use_scalar = true;
                break;
            }
            let va = i32x4(a[i] as i32, a[i + 1] as i32, a[i + 2] as i32, a[i + 3] as i32);
            let vb = i32x4(b[i] as i32, b[i + 1] as i32, b[i + 2] as i32, b[i + 3] as i32);
            let sum = i32x4_add(va, vb);
            let eq0 = i32x4_eq(sum, zero);
            all_ok = i32x4_relaxed_laneselect(all_ok, zero, eq0);
            i += 4;
        }
        if !use_scalar {
            if !i32x4_all_true(all_ok) {
                return false;
            }
            while i < n {
                if a[i] + b[i] != 0 {
                    return false;
                }
                i += 1;
            }
            return true;
        }
    }
    for i in 0..n {
        if a[i] + b[i] != 0 {
            return false;
        }
    }
    true
}
