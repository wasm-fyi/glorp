use core::arch::wasm32::{
    f32x4_mul, f32x4_relaxed_madd, f32x4_splat, v128_load, v128_store,
};
use num_complex::Complex;
use rustfft::{Fft, FftPlanner};
use std::sync::Arc;

pub const N: usize = 64;
pub const AREA: usize = N * N;

pub struct Fft2D {
    fwd: Arc<dyn Fft<f32>>,
    inv: Arc<dyn Fft<f32>>,
    scratch: Vec<Complex<f32>>,
    transposed: Vec<Complex<f32>>,
}

impl Fft2D {
    pub fn new() -> Self {
        let mut planner = FftPlanner::<f32>::new();
        let fwd = planner.plan_fft_forward(N);
        let inv = planner.plan_fft_inverse(N);
        let scratch_len = fwd.get_inplace_scratch_len().max(inv.get_inplace_scratch_len());
        Self {
            fwd,
            inv,
            scratch: vec![Complex::new(0.0, 0.0); scratch_len],
            transposed: vec![Complex::new(0.0, 0.0); AREA],
        }
    }

    fn transpose(src: &[Complex<f32>], dst: &mut [Complex<f32>]) {
        for y in 0..N {
            for x in 0..N {
                dst[x * N + y] = src[y * N + x];
            }
        }
    }

    pub fn forward_2d(&mut self, buf: &mut [Complex<f32>]) {
        for r in 0..N {
            let row = &mut buf[r * N..(r + 1) * N];
            self.fwd.process_with_scratch(row, &mut self.scratch);
        }
        Self::transpose(buf, &mut self.transposed);
        for c in 0..N {
            let col = &mut self.transposed[c * N..(c + 1) * N];
            self.fwd.process_with_scratch(col, &mut self.scratch);
        }
        Self::transpose(&self.transposed, buf);
    }

    pub fn inverse_2d_real(&mut self, buf: &mut [Complex<f32>], real_out: &mut [f32]) {
        for r in 0..N {
            let row = &mut buf[r * N..(r + 1) * N];
            self.inv.process_with_scratch(row, &mut self.scratch);
        }
        Self::transpose(buf, &mut self.transposed);
        for c in 0..N {
            let col = &mut self.transposed[c * N..(c + 1) * N];
            self.inv.process_with_scratch(col, &mut self.scratch);
        }
        Self::transpose(&self.transposed, buf);

        let inv_area = 1.0 / (AREA as f32);
        for i in 0..AREA {
            real_out[i] = buf[i].re * inv_area;
        }
    }
}

/// Vectorized relaxed-SIMD windowing & normalization: out[i] = (src[i] - mean) * inv_norm * hann[i]
pub fn normalize_and_window_relaxed(
    src: &[f32; AREA],
    hann: &[f32; AREA],
    mean: f32,
    inv_norm: f32,
    dst: &mut [Complex<f32>; AREA],
) {
    let mut windowed = [0.0f32; AREA];
    unsafe {
        let v_neg_mean_norm = f32x4_splat(-mean * inv_norm);
        let v_inv_norm = f32x4_splat(inv_norm);
        for i in (0..AREA).step_by(4) {
            let s = v128_load(src.as_ptr().add(i) as *const _);
            let h = v128_load(hann.as_ptr().add(i) as *const _);
            let norm = f32x4_relaxed_madd(s, v_inv_norm, v_neg_mean_norm);
            let w = f32x4_mul(norm, h);
            v128_store(windowed.as_mut_ptr().add(i) as *mut _, w);
        }
    }
    for i in 0..AREA {
        dst[i] = Complex::new(windowed[i], 0.0);
    }
}

/// Vectorized relaxed-SIMD online MOSSE numerator & denominator update:
/// A[i] = (1 - eta) * A[i] + eta * G[i] * conj(F[i])
/// B[i] = (1 - eta) * B[i] + eta * (F[i].re^2 + F[i].im^2)
pub fn mosse_ema_update_relaxed(
    a_num: &mut [Complex<f32>; AREA],
    b_den: &mut [f32; AREA],
    g_hat: &[Complex<f32>; AREA],
    f_hat: &[Complex<f32>; AREA],
    eta: f32,
) {
    let one_m_eta = 1.0 - eta;
    let mut f_mag2 = [0.0f32; AREA];
    for i in 0..AREA {
        let f = f_hat[i];
        let g = g_hat[i];
        let gc_re = g.re * f.re + g.im * f.im;
        let gc_im = g.im * f.re - g.re * f.im;
        a_num[i] = Complex::new(
            one_m_eta * a_num[i].re + eta * gc_re,
            one_m_eta * a_num[i].im + eta * gc_im,
        );
        f_mag2[i] = f.re * f.re + f.im * f.im;
    }

    unsafe {
        let v_eta = f32x4_splat(eta);
        let v_one_m = f32x4_splat(one_m_eta);
        for i in (0..AREA).step_by(4) {
            let b = v128_load(b_den.as_ptr().add(i) as *const _);
            let fm = v128_load(f_mag2.as_ptr().add(i) as *const _);
            let upd = f32x4_relaxed_madd(v_eta, fm, f32x4_mul(v_one_m, b));
            v128_store(b_den.as_mut_ptr().add(i) as *mut _, upd);
        }
    }
}
