use core::arch::wasm32::*;
use num_complex::Complex64;

/// Computes elementwise spectral solve: out[k] = conj(lambda[k]) * b_hat[k] / (|lambda[k]|^2 + alpha)
/// using Wasm 3.0 `f64x2_relaxed_madd` for complex magnitude-squared and conjugate products.
#[inline(never)]
pub fn spectral_divide_relaxed(
    lambda: &[Complex64],
    b_hat: &[Complex64],
    out: &mut [Complex64],
    alpha: f64,
    inv_n: f64,
) {
    let n = lambda.len();
    let alpha_vec = f64x2_splat(alpha);
    let inv_n_vec = f64x2_splat(inv_n);

    for k in 0..n {
        let lr = lambda[k].re;
        let li = lambda[k].im;
        let br = b_hat[k].re;
        let bi = b_hat[k].im;

        // Pack (lr, br) and (li, bi) to compute lr*lr + li*li + alpha and lr*br + li*bi via relaxed madd
        let v_a = f64x2(lr, lr);
        let v_b = f64x2(lr, br);
        let v_c = f64x2(li, li);
        let v_d = f64x2(li, bi);

        let prod_ac = f64x2_mul(v_c, v_d);
        let acc = f64x2_relaxed_madd(v_a, v_b, prod_ac);
        let denom_re = f64x2_add(acc, f64x2(alpha, 0.0));

        let denom = f64x2_extract_lane::<0>(denom_re).max(1e-18);
        let num_re = f64x2_extract_lane::<1>(denom_re);
        // imag part of conj(lambda) * b_hat = lr * bi - li * br
        let num_im = f64x2_extract_lane::<0>(f64x2_relaxed_nmadd(
            f64x2_splat(li),
            f64x2_splat(br),
            f64x2_mul(f64x2_splat(lr), f64x2_splat(bi)),
        ));

        let scale = f64x2_mul(f64x2_splat(1.0 / denom), inv_n_vec);
        let res = f64x2_mul(f64x2(num_re, num_im), scale);
        out[k] = Complex64::new(
            f64x2_extract_lane::<0>(res),
            f64x2_extract_lane::<1>(res),
        );
    }

    let _ = alpha_vec;
}

/// Evaluates cyclic convolution residual `||C*x - b||_2` using Wasm 3.0 `f64x2_relaxed_madd`.
#[inline(never)]
pub fn cyclic_residual_norm_relaxed(c: &[f64], x: &[f64], b: &[f64]) -> f64 {
    let n = c.len();
    let mut err_sq = 0.0_f64;

    // For each row i, y[i] = sum_{j=0..n} c[(i + n - j) % n] * x[j]
    // Process 2 columns at a time using f64x2_relaxed_madd.
    for i in 0..n {
        let mut acc = f64x2_splat(0.0);
        let mut j = 0;
        while j + 1 < n {
            let idx0 = (i + n - j) % n;
            let idx1 = (i + n - (j + 1)) % n;
            let cv = f64x2(c[idx0], c[idx1]);
            let xv = f64x2(x[j], x[j + 1]);
            acc = f64x2_relaxed_madd(cv, xv, acc);
            j += 2;
        }
        let mut sum = f64x2_extract_lane::<0>(acc) + f64x2_extract_lane::<1>(acc);
        if j < n {
            let idx = (i + n - j) % n;
            sum += c[idx] * x[j];
        }
        let diff = sum - b[i];
        err_sq += diff * diff;
    }

    err_sq.sqrt()
}
