use core::arch::wasm32::*;
use crate::mem64::DIM;

#[inline]
pub fn dot_relaxed(a: &[f32; DIM], b: &[f32; DIM]) -> f32 {
    unsafe {
        let mut acc0 = f32x4_splat(0.0);
        let mut acc1 = f32x4_splat(0.0);
        let mut i = 0;
        while i < DIM {
            let va0 = v128_load(a.as_ptr().add(i) as *const v128);
            let vb0 = v128_load(b.as_ptr().add(i) as *const v128);
            let va1 = v128_load(a.as_ptr().add(i + 4) as *const v128);
            let vb1 = v128_load(b.as_ptr().add(i + 4) as *const v128);
            acc0 = f32x4_relaxed_madd(va0, vb0, acc0);
            acc1 = f32x4_relaxed_madd(va1, vb1, acc1);
            i += 8;
        }
        let sum = f32x4_add(acc0, acc1);
        f32x4_extract_lane::<0>(sum)
            + f32x4_extract_lane::<1>(sum)
            + f32x4_extract_lane::<2>(sum)
            + f32x4_extract_lane::<3>(sum)
    }
}

#[inline]
pub fn sqdist_relaxed(a: &[f32; DIM], b: &[f32; DIM]) -> f32 {
    unsafe {
        let mut acc0 = f32x4_splat(0.0);
        let mut acc1 = f32x4_splat(0.0);
        let mut i = 0;
        while i < DIM {
            let va0 = v128_load(a.as_ptr().add(i) as *const v128);
            let vb0 = v128_load(b.as_ptr().add(i) as *const v128);
            let d0 = f32x4_sub(va0, vb0);
            let va1 = v128_load(a.as_ptr().add(i + 4) as *const v128);
            let vb1 = v128_load(b.as_ptr().add(i + 4) as *const v128);
            let d1 = f32x4_sub(va1, vb1);
            acc0 = f32x4_relaxed_madd(d0, d0, acc0);
            acc1 = f32x4_relaxed_madd(d1, d1, acc1);
            i += 8;
        }
        let sum = f32x4_add(acc0, acc1);
        f32x4_extract_lane::<0>(sum)
            + f32x4_extract_lane::<1>(sum)
            + f32x4_extract_lane::<2>(sum)
            + f32x4_extract_lane::<3>(sum)
    }
}

pub fn normalize_in_place(v: &mut [f32; DIM]) {
    let norm_sq = dot_relaxed(v, v);
    let inv = 1.0 / norm_sq.max(1e-12).sqrt();
    for x in v.iter_mut() {
        *x *= inv;
    }
}
