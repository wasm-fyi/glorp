use alloc::vec;
use alloc::vec::Vec;
use core::arch::wasm32::*;

#[inline]
pub fn simd_dot(a: &[f64], b: &[f64]) -> f64 {
    let n = a.len();
    let mut i = 0;
    let mut sum = 0.0;
    unsafe {
        let mut acc = f64x2_splat(0.0);
        while i + 1 < n {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            acc = f64x2_add(acc, f64x2_mul(va, vb));
            i += 2;
        }
        sum += f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
    }
    if i < n {
        sum += a[i] * b[i];
    }
    sum
}

#[inline]
pub fn simd_norm2(a: &[f64]) -> f64 {
    libm::sqrt(simd_dot(a, a))
}

#[inline]
pub fn simd_axpy_slice(y: &mut [f64], alpha: f64, x: &[f64]) {
    let n = y.len();
    let mut i = 0;
    unsafe {
        let va = f64x2_splat(alpha);
        while i + 1 < n {
            let vy = v128_load(y.as_ptr().add(i) as *const v128);
            let vx = v128_load(x.as_ptr().add(i) as *const v128);
            v128_store(y.as_mut_ptr().add(i) as *mut v128, f64x2_add(vy, f64x2_mul(va, vx)));
            i += 2;
        }
    }
    if i < n {
        y[i] += alpha * x[i];
    }
}

pub fn simd_matvec_row_major(a: &[f64], n: usize, x: &[f64], y: &mut [f64]) {
    for i in 0..n {
        y[i] = simd_dot(&a[i * n..(i + 1) * n], x);
    }
}

/// Solves (A - mu * I) * y = b using partial-pivoting LU with SIMD128 row operations
/// and Parlett's singular-shift safeguard for exact-eigenvalue convergence.
pub fn shifted_lu_solve(a: &[f64], mu: f64, b: &[f64], n: usize, lu_buf: &mut [f64], y: &mut [f64]) {
    lu_buf.copy_from_slice(a);
    for i in 0..n {
        lu_buf[i * n + i] -= mu;
    }

    let mut piv: Vec<usize> = (0..n).collect();
    let mut scale_norm = 0.0;
    for v in lu_buf.iter() {
        let av = libm::fabs(*v);
        if av > scale_norm {
            scale_norm = av;
        }
    }
    let eps_pivot = 1e-15 * scale_norm.max(1.0);

    for k in 0..n {
        let mut p_row = k;
        let mut max_val = libm::fabs(lu_buf[k * n + k]);
        for i in (k + 1)..n {
            let v = libm::fabs(lu_buf[i * n + k]);
            if v > max_val {
                max_val = v;
                p_row = i;
            }
        }
        if p_row != k {
            piv.swap(k, p_row);
            let rk = k * n;
            let rp = p_row * n;
            let mut j = 0;
            unsafe {
                while j + 1 < n {
                    let vk = v128_load(lu_buf.as_ptr().add(rk + j) as *const v128);
                    let vp = v128_load(lu_buf.as_ptr().add(rp + j) as *const v128);
                    v128_store(lu_buf.as_mut_ptr().add(rk + j) as *mut v128, vp);
                    v128_store(lu_buf.as_mut_ptr().add(rp + j) as *mut v128, vk);
                    j += 2;
                }
            }
            if j < n {
                lu_buf.swap(rk + j, rp + j);
            }
        }

        let mut diag = lu_buf[k * n + k];
        if libm::fabs(diag) < eps_pivot {
            diag = libm::copysign(eps_pivot, diag);
            lu_buf[k * n + k] = diag;
        }
        let inv_diag = 1.0 / diag;
        let rk_tail = k * n + (k + 1);
        let tail_len = n - (k + 1);
        if tail_len > 0 {
            for i in (k + 1)..n {
                let mult = lu_buf[i * n + k] * inv_diag;
                lu_buf[i * n + k] = mult;
                if mult != 0.0 {
                    let ri_tail = i * n + (k + 1);
                    let (lo, hi) = if rk_tail < ri_tail {
                        let (a_part, b_part) = lu_buf.split_at_mut(ri_tail);
                        (&a_part[rk_tail..rk_tail + tail_len], &mut b_part[..tail_len])
                    } else {
                        let (a_part, b_part) = lu_buf.split_at_mut(rk_tail);
                        (&b_part[..tail_len], &mut a_part[ri_tail..ri_tail + tail_len])
                    };
                    simd_axpy_slice(hi, -mult, lo);
                }
            }
        }
    }

    // Forward substitution L * z = P * b
    for i in 0..n {
        y[i] = b[piv[i]];
    }
    for i in 1..n {
        let sum = simd_dot(&lu_buf[i * n..i * n + i], &y[..i]);
        y[i] -= sum;
    }

    // Backward substitution U * y = z
    for i in (0..n).rev() {
        let mut s = y[i];
        if i + 1 < n {
            s -= simd_dot(&lu_buf[i * n + i + 1..(i + 1) * n], &y[i + 1..n]);
        }
        y[i] = s / lu_buf[i * n + i];
    }
}

pub struct RqiResult {
    pub lambda: f64,
    pub x: Vec<f64>,
    pub iters: usize,
    pub residual: f64,
    pub init_residual: f64,
}

/// Runs Rayleigh Quotient Cubic Iteration on symmetric n x n matrix A (row-major).
pub fn rayleigh_quotient_iterate(
    a: &[f64],
    n: usize,
    x0: &[f64],
    tol: f64,
    max_iters: usize,
) -> RqiResult {
    let mut x = x0.to_vec();
    let x0_norm = simd_norm2(&x);
    for v in &mut x {
        *v /= x0_norm;
    }

    let mut ax = vec![0.0; n];
    let mut lu_buf = vec![0.0; n * n];
    let mut y = vec![0.0; n];
    let mut mu: f64;
    let mut res_norm: f64;
    let mut init_res = 0.0;
    let mut iters = 0;

    for iter in 0..max_iters {
        simd_matvec_row_major(a, n, &x, &mut ax);
        mu = simd_dot(&x, &ax);
        simd_axpy_slice(&mut ax, -mu, &x);
        res_norm = simd_norm2(&ax);
        if iter == 0 {
            init_res = res_norm;
        }
        if res_norm <= tol {
            iters = iter;
            break;
        }
        iters = iter + 1;

        shifted_lu_solve(a, mu, &x, n, &mut lu_buf, &mut y);
        let yn = simd_norm2(&y);
        if yn < 1e-30 {
            break;
        }
        let inv_yn = 1.0 / yn;
        for i in 0..n {
            x[i] = y[i] * inv_yn;
        }
        // Align sign so first dominant component is positive
        let mut max_i = 0;
        let mut max_a = 0.0;
        for (i, &v) in x.iter().enumerate() {
            if libm::fabs(v) > max_a {
                max_a = libm::fabs(v);
                max_i = i;
            }
        }
        if x[max_i] < 0.0 {
            for v in &mut x {
                *v = -*v;
            }
        }
    }

    simd_matvec_row_major(a, n, &x, &mut ax);
    mu = simd_dot(&x, &ax);
    simd_axpy_slice(&mut ax, -mu, &x);
    res_norm = simd_norm2(&ax);

    RqiResult {
        lambda: mu,
        x,
        iters,
        residual: res_norm,
        init_residual: init_res,
    }
}
