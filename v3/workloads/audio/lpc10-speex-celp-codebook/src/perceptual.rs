//! Perceptual weighting filter W(z) = A(z/g1)/A(z/g2), synthesis impulse
//! response h[0..40], autocorrelation matrix Phi = H^T H, and backward-filtered
//! target correlation d = H^T x_w using Wasm 3.0 relaxed-SIMD FMA.

use crate::lpc::{weight_lpc, LPC_ORDER, SUBFRAME_LEN};

#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

/// All-pole IIR filter `1 / A(z)` over `input[0..n]`, updating `mem[0..10]`.
pub fn syn_filter(
    a: &[f32; LPC_ORDER + 1],
    input: &[f32],
    output: &mut [f32],
    mem: &mut [f32; LPC_ORDER],
) {
    let n = input.len();
    for i in 0..n {
        let mut s = input[i];
        for k in 0..LPC_ORDER {
            s -= a[k + 1] * mem[k];
        }
        s = s.clamp(-32768.0, 32768.0);
        output[i] = s;
        for k in (1..LPC_ORDER).rev() {
            mem[k] = mem[k - 1];
        }
        mem[0] = s;
    }
}

/// FIR analysis residual filter `A(z)` over `input[0..n]` with previous tail `hist`.
pub fn residual_filter(
    a: &[f32; LPC_ORDER + 1],
    hist: &[f32; LPC_ORDER],
    input: &[f32],
    output: &mut [f32],
) {
    let n = input.len();
    for i in 0..n {
        let mut s = input[i];
        for k in 1..=LPC_ORDER {
            let xk = if i >= k {
                input[i - k]
            } else {
                hist[LPC_ORDER - (k - i)]
            };
            s += a[k] * xk;
        }
        output[i] = s;
    }
}

/// Computes perceptual weighted synthesis impulse response `h[0..40]` for
/// `H_w(z) = A(z) / (A(z) * A(z/g1)) * (A(z/g1)/A(z/g2))` -> `1 / A(z/gamma1)`.
pub fn compute_weighted_impulse(a: &[f32; LPC_ORDER + 1], gamma1: f32) -> [f32; SUBFRAME_LEN] {
    let ag = weight_lpc(a, gamma1);
    let mut h = [0.0f32; SUBFRAME_LEN];
    let mut mem = [0.0f32; LPC_ORDER];
    let mut imp = [0.0f32; SUBFRAME_LEN];
    imp[0] = 1.0;
    syn_filter(&ag, &imp, &mut h, &mut mem);
    h
}

/// Vectorized inner product over `len` floats using Wasm 3.0 `f32x4_relaxed_madd`.
#[inline]
pub fn dot_rsimd(a: &[f32], b: &[f32]) -> f32 {
    let n = a.len().min(b.len());
    #[cfg(target_arch = "wasm32")]
    unsafe {
        let mut acc = f32x4_splat(0.0);
        let mut i = 0usize;
        while i + 4 <= n {
            let va = v128_load(a.as_ptr().add(i) as *const v128);
            let vb = v128_load(b.as_ptr().add(i) as *const v128);
            acc = f32x4_relaxed_madd(va, vb, acc);
            i += 4;
        }
        let mut sum = f32x4_extract_lane::<0>(acc)
            + f32x4_extract_lane::<1>(acc)
            + f32x4_extract_lane::<2>(acc)
            + f32x4_extract_lane::<3>(acc);
        while i < n {
            sum += a[i] * b[i];
            i += 1;
        }
        sum
    }
    #[cfg(not(target_arch = "wasm32"))]
    {
        a.iter().zip(b.iter()).map(|(x, y)| x * y).sum()
    }
}

/// Builds symmetric 40x40 impulse correlation matrix `Phi = H^T H` and
/// target correlation vector `d = H^T x2` using relaxed-SIMD FMA.
pub fn build_acelp_corr(
    h: &[f32; SUBFRAME_LEN],
    target: &[f32; SUBFRAME_LEN],
    phi_out: &mut [f32; SUBFRAME_LEN * SUBFRAME_LEN],
    d_out: &mut [f32; SUBFRAME_LEN],
) {
    // d[i] = sum_{n=i}^{39} target[n] * h[n - i]
    for i in 0..SUBFRAME_LEN {
        let len = SUBFRAME_LEN - i;
        d_out[i] = dot_rsimd(&target[i..i + len], &h[0..len]);
    }

    // Phi[i, j] = sum_{n=max(i,j)}^{39} h[n - i] * h[n - j]
    for i in 0..SUBFRAME_LEN {
        for j in i..SUBFRAME_LEN {
            let len = SUBFRAME_LEN - j;
            let v = dot_rsimd(&h[(j - i)..(j - i + len)], &h[0..len]);
            phi_out[i * SUBFRAME_LEN + j] = v;
            phi_out[j * SUBFRAME_LEN + i] = v;
        }
    }
}
