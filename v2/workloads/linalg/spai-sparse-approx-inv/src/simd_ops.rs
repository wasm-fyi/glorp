//! Explicit Wasm SIMD128 (`f64x2`) vector kernels for dense/sparse inner products and norms.

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::{
    f64x2_add, f64x2_extract_lane, f64x2_mul, f64x2_splat, v128, v128_load, v128_store,
};

/// Computes the Euclidean dot product `sum_i a[i] * b[i]` using 2-lane `f64x2` SIMD128.
#[inline]
pub fn dot_f64(a: &[f64], b: &[f64]) -> f64 {
    let n = a.len().min(b.len());
    #[cfg(target_arch = "wasm32")]
    {
        let mut acc0 = f64x2_splat(0.0);
        let mut acc1 = f64x2_splat(0.0);
        let mut i = 0usize;
        unsafe {
            while i + 4 <= n {
                let va0 = v128_load(a.as_ptr().add(i) as *const _);
                let vb0 = v128_load(b.as_ptr().add(i) as *const _);
                let va1 = v128_load(a.as_ptr().add(i + 2) as *const _);
                let vb1 = v128_load(b.as_ptr().add(i + 2) as *const _);
                acc0 = f64x2_add(acc0, f64x2_mul(va0, vb0));
                acc1 = f64x2_add(acc1, f64x2_mul(va1, vb1));
                i += 4;
            }
            if i + 2 <= n {
                let va = v128_load(a.as_ptr().add(i) as *const _);
                let vb = v128_load(b.as_ptr().add(i) as *const _);
                acc0 = f64x2_add(acc0, f64x2_mul(va, vb));
                i += 2;
            }
        }
        let combined = f64x2_add(acc0, acc1);
        let mut sum = f64x2_extract_lane::<0>(combined) + f64x2_extract_lane::<1>(combined);
        while i < n {
            sum += a[i] * b[i];
            i += 1;
        }
        sum
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut sum = 0.0;
        for i in 0..n {
            sum += a[i] * b[i];
        }
        sum
    }
}

/// Computes squared Euclidean norm `sum_i a[i]^2` using `f64x2` SIMD128.
#[inline]
pub fn norm2_sq_f64(a: &[f64]) -> f64 {
    let n = a.len();
    #[cfg(target_arch = "wasm32")]
    {
        let mut acc0 = f64x2_splat(0.0);
        let mut acc1 = f64x2_splat(0.0);
        let mut i = 0usize;
        unsafe {
            while i + 4 <= n {
                let v0 = v128_load(a.as_ptr().add(i) as *const _);
                let v1 = v128_load(a.as_ptr().add(i + 2) as *const _);
                acc0 = f64x2_add(acc0, f64x2_mul(v0, v0));
                acc1 = f64x2_add(acc1, f64x2_mul(v1, v1));
                i += 4;
            }
            if i + 2 <= n {
                let v = v128_load(a.as_ptr().add(i) as *const _);
                acc0 = f64x2_add(acc0, f64x2_mul(v, v));
                i += 2;
            }
        }
        let combined = f64x2_add(acc0, acc1);
        let mut sum = f64x2_extract_lane::<0>(combined) + f64x2_extract_lane::<1>(combined);
        while i < n {
            sum += a[i] * a[i];
            i += 1;
        }
        sum
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        let mut sum = 0.0;
        for i in 0..n {
            sum += a[i] * a[i];
        }
        sum
    }
}

/// Performs `y[i] += alpha * x[i]` using `f64x2` SIMD128.
#[inline]
pub fn axpy_f64(alpha: f64, x: &[f64], y: &mut [f64]) {
    let n = x.len().min(y.len());
    #[cfg(target_arch = "wasm32")]
    {
        let va: v128 = f64x2_splat(alpha);
        let mut i = 0usize;
        unsafe {
            while i + 2 <= n {
                let vx = v128_load(x.as_ptr().add(i) as *const _);
                let vy = v128_load(y.as_ptr().add(i) as *const _);
                let res = f64x2_add(vy, f64x2_mul(va, vx));
                v128_store(y.as_mut_ptr().add(i) as *mut _, res);
                i += 2;
            }
        }
        while i < n {
            y[i] += alpha * x[i];
            i += 1;
        }
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        for i in 0..n {
            y[i] += alpha * x[i];
        }
    }
}
