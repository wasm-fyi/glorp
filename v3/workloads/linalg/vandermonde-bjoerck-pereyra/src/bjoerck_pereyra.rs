use core::arch::wasm32::{
    f64x2_add, f64x2_mul, f64x2_splat, i64x2_relaxed_laneselect, i64x2_splat, v128, v128_load,
    v128_store,
};
use libm::{fabs, sqrt};
use smallvec::SmallVec;

/// Vectorized Horner polynomial evaluation at pairs of nodes (alpha[i], alpha[i+1])
/// using Wasm 3.0 relaxed-SIMD laneselect + simd128.
#[inline(never)]
pub fn eval_vandermonde_transpose_simd(alpha: &[f64], coeffs: &[f64]) -> SmallVec<[f64; 64]> {
    let n = alpha.len();
    let mut out: SmallVec<[f64; 64]> = SmallVec::with_capacity(n);
    out.resize(n, 0.0);
    if n == 0 || coeffs.is_empty() {
        return out;
    }

    let mask: v128 = i64x2_splat(-1);
    let zero: v128 = f64x2_splat(0.0);
    let c_last = f64x2_splat(coeffs[n - 1]);

    let mut i = 0usize;
    unsafe {
        while i + 1 < n {
            let x = i64x2_relaxed_laneselect(v128_load(alpha.as_ptr().add(i) as *const v128), zero, mask);
            let mut acc = c_last;
            for k in (0..(n - 1)).rev() {
                let ck = f64x2_splat(coeffs[k]);
                acc = f64x2_add(f64x2_mul(acc, x), ck);
            }
            v128_store(out.as_mut_ptr().add(i) as *mut v128, acc);
            i += 2;
        }
    }
    if i < n {
        let x = alpha[i];
        let mut acc = coeffs[n - 1];
        for k in (0..(n - 1)).rev() {
            acc = acc * x + coeffs[k];
        }
        out[i] = acc;
    }
    out
}

/// Computes primal Vandermonde product y = V * x where V_{i,j} = alpha[j]^i
/// using Wasm 3.0 relaxed-SIMD across pairs of columns.
#[inline(never)]
pub fn eval_vandermonde_primal_simd(alpha: &[f64], x: &[f64]) -> SmallVec<[f64; 64]> {
    let n = alpha.len();
    let mut y: SmallVec<[f64; 64]> = SmallVec::with_capacity(n);
    y.resize(n, 0.0);
    let mut p: SmallVec<[f64; 64]> = SmallVec::with_capacity(n);
    p.extend_from_slice(x);

    let mask: v128 = i64x2_splat(-1);
    let zero: v128 = f64x2_splat(0.0);

    for row in 0..n {
        let mut sum = 0.0;
        for &val in &p {
            sum += val;
        }
        y[row] = sum;
        if row + 1 < n {
            let mut j = 0usize;
            unsafe {
                while j + 1 < n {
                    let va = i64x2_relaxed_laneselect(
                        v128_load(alpha.as_ptr().add(j) as *const v128),
                        zero,
                        mask,
                    );
                    let vp = v128_load(p.as_ptr().add(j) as *const v128);
                    v128_store(p.as_mut_ptr().add(j) as *mut v128, f64x2_mul(vp, va));
                    j += 2;
                }
            }
            if j < n {
                p[j] *= alpha[j];
            }
        }
    }
    y
}

/// Solves primal Vandermonde system V * x = b (V_{i,j} = alpha[j]^i) in O(n^2)
/// via Bjoerck-Pereyra algorithm without forming V.
pub fn solve_vandermonde_primal(alpha: &[f64], b: &[f64]) -> SmallVec<[f64; 64]> {
    let n = alpha.len();
    let mut x: SmallVec<[f64; 64]> = SmallVec::with_capacity(n);
    x.extend_from_slice(b);
    if n <= 1 {
        return x;
    }

    for k in 0..(n - 1) {
        let ak = alpha[k];
        for i in ((k + 1)..n).rev() {
            x[i] -= ak * x[i - 1];
        }
    }

    for k in (0..(n - 1)).rev() {
        for i in (k + 1)..n {
            x[i] /= alpha[i] - alpha[i - k - 1];
        }
        for i in k..(n - 1) {
            x[i] -= x[i + 1];
        }
    }
    x
}

/// Solves dual / polynomial interpolation Vandermonde system V^T * a = f
/// in O(n^2) via Newton divided differences and progressive Horner unfolding.
pub fn solve_vandermonde_dual(alpha: &[f64], f: &[f64]) -> (SmallVec<[f64; 64]>, SmallVec<[f64; 64]>) {
    let n = alpha.len();
    let mut c: SmallVec<[f64; 64]> = SmallVec::with_capacity(n);
    c.extend_from_slice(f);
    if n <= 1 {
        return (c.clone(), c);
    }

    // Stage 1: Divided difference table (keep a copy of Newton coefficients)
    for k in 0..(n - 1) {
        for i in ((k + 1)..n).rev() {
            c[i] = (c[i] - c[i - 1]) / (alpha[i] - alpha[i - k - 1]);
        }
    }
    let newton_coeffs = c.clone();

    // Stage 2: Convert Newton basis to monomial coefficients
    for k in (0..(n - 1)).rev() {
        let ak = alpha[k];
        for i in k..(n - 1) {
            c[i] -= ak * c[i + 1];
        }
    }
    (c, newton_coeffs)
}

/// Evaluates a Newton-form polynomial p(x) = sum_{k=0}^{n-1} c_k prod_{j<k} (x - alpha[j])
/// at arbitrary evaluation points `xs` using nested Horner-Newton evaluation and Wasm 3.0 relaxed-SIMD.
#[inline(never)]
pub fn eval_newton_poly_simd(alpha: &[f64], newton_coeffs: &[f64], xs: &[f64]) -> SmallVec<[f64; 64]> {
    let n = newton_coeffs.len();
    let m = xs.len();
    let mut out: SmallVec<[f64; 64]> = SmallVec::with_capacity(m);
    out.resize(m, 0.0);
    if n == 0 || m == 0 {
        return out;
    }

    let mask: v128 = i64x2_splat(-1);
    let zero: v128 = f64x2_splat(0.0);
    let c_last = f64x2_splat(newton_coeffs[n - 1]);

    let mut i = 0usize;
    unsafe {
        while i + 1 < m {
            let x = i64x2_relaxed_laneselect(v128_load(xs.as_ptr().add(i) as *const v128), zero, mask);
            let mut acc = c_last;
            for k in (0..(n - 1)).rev() {
                let ak = f64x2_splat(alpha[k]);
                let ck = f64x2_splat(newton_coeffs[k]);
                let diff = core::arch::wasm32::f64x2_sub(x, ak);
                acc = f64x2_add(f64x2_mul(acc, diff), ck);
            }
            v128_store(out.as_mut_ptr().add(i) as *mut v128, acc);
            i += 2;
        }
    }
    if i < m {
        let x = xs[i];
        let mut acc = newton_coeffs[n - 1];
        for k in (0..(n - 1)).rev() {
            acc = acc * (x - alpha[k]) + newton_coeffs[k];
        }
        out[i] = acc;
    }
    out
}

pub fn relative_l2_error(actual: &[f64], expected: &[f64]) -> f64 {
    let mut num = 0.0;
    let mut den = 0.0;
    for (a, e) in actual.iter().zip(expected.iter()) {
        let d = *a - *e;
        num += d * d;
        den += (*e) * (*e);
    }
    let dnorm = sqrt(den);
    sqrt(num) / if dnorm > 1.0 { dnorm } else { 1.0 }
}

pub fn max_componentwise_rel_error(actual: &[f64], expected: &[f64]) -> f64 {
    let mut m = 0.0;
    for (a, e) in actual.iter().zip(expected.iter()) {
        let denom = fabs(*e);
        if denom > 1e-14 {
            let err = fabs(*a - *e) / denom;
            if err > m {
                m = err;
            }
        }
    }
    m
}
