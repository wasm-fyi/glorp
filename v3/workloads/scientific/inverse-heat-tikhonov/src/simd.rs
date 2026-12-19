use core::arch::wasm32::*;

/// Computes squared L2 error and dot products on f32 arrays using Wasm 3.0 relaxed-SIMD.
pub fn simd_l2_diff_f32(a: &[f32], b: &[f32]) -> (f32, f32) {
    let n = a.len().min(b.len());
    let mut acc_diff = f32x4_splat(0.0);
    let mut acc_ref = f32x4_splat(0.0);
    let mask = i32x4_splat(-1);

    let mut i = 0;
    while i + 4 <= n {
        let va = unsafe { v128_load(a.as_ptr().add(i) as *const v128) };
        let vb = unsafe { v128_load(b.as_ptr().add(i) as *const v128) };
        let va_sel = i32x4_relaxed_laneselect(va, f32x4_splat(0.0), mask);
        let diff = f32x4_sub(va_sel, vb);
        acc_diff = f32x4_relaxed_madd(diff, diff, acc_diff);
        acc_ref = f32x4_relaxed_madd(vb, vb, acc_ref);
        i += 4;
    }

    let mut sum_diff = f32x4_extract_lane::<0>(acc_diff)
        + f32x4_extract_lane::<1>(acc_diff)
        + f32x4_extract_lane::<2>(acc_diff)
        + f32x4_extract_lane::<3>(acc_diff);
    let mut sum_ref = f32x4_extract_lane::<0>(acc_ref)
        + f32x4_extract_lane::<1>(acc_ref)
        + f32x4_extract_lane::<2>(acc_ref)
        + f32x4_extract_lane::<3>(acc_ref);

    while i < n {
        let d = a[i] - b[i];
        sum_diff += d * d;
        sum_ref += b[i] * b[i];
        i += 1;
    }
    (sum_diff, sum_ref)
}
