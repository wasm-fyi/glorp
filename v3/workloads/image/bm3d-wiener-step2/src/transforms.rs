//! Orthonormal 2D 8x8 DCT-II / IDCT-II + 1D Walsh-Hadamard / Unitary RustFFT
//! collaborative 3D transforms for BM3D Stage 1 and Stage 2.

use libm::{cosf, sqrtf};
use num_complex::Complex;
use rustfft::{Fft, FftPlanner};
use std::sync::Arc;

pub const PATCH_SIZE: usize = 8;

/// Precomputed 8x8 orthonormal DCT-II basis matrix `C[u][x]` (`C * C^T = I`).
pub struct Dct8Basis {
    pub c: [[f32; 8]; 8],
}

impl Dct8Basis {
    pub fn new() -> Self {
        let mut c = [[0.0f32; 8]; 8];
        let s0 = sqrtf(1.0 / 8.0);
        let sk = sqrtf(2.0 / 8.0);
        for u in 0..8 {
            let alpha = if u == 0 { s0 } else { sk };
            for x in 0..8 {
                let angle = core::f32::consts::PI * (2.0 * x as f32 + 1.0) * (u as f32) / 16.0;
                c[u][x] = alpha * cosf(angle);
            }
        }
        Self { c }
    }

    /// Forward separable 2D orthonormal 8x8 DCT-II: `out = C * patch * C^T`.
    #[inline]
    pub fn forward_2d(&self, patch: &[f32; 64], out: &mut [f32; 64]) {
        let mut tmp = [0.0f32; 64];
        // 1D DCT along rows
        for r in 0..8 {
            let row = &patch[r * 8..r * 8 + 8];
            for u in 0..8 {
                let b = &self.c[u];
                tmp[r * 8 + u] = row[0] * b[0]
                    + row[1] * b[1]
                    + row[2] * b[2]
                    + row[3] * b[3]
                    + row[4] * b[4]
                    + row[5] * b[5]
                    + row[6] * b[6]
                    + row[7] * b[7];
            }
        }
        // 1D DCT along columns
        for col in 0..8 {
            for v in 0..8 {
                let b = &self.c[v];
                out[v * 8 + col] = tmp[col] * b[0]
                    + tmp[8 + col] * b[1]
                    + tmp[16 + col] * b[2]
                    + tmp[24 + col] * b[3]
                    + tmp[32 + col] * b[4]
                    + tmp[40 + col] * b[5]
                    + tmp[48 + col] * b[6]
                    + tmp[56 + col] * b[7];
            }
        }
    }

    /// Inverse separable 2D orthonormal 8x8 IDCT-II: `out = C^T * coeff * C`.
    #[inline]
    pub fn inverse_2d(&self, coeff: &[f32; 64], out: &mut [f32; 64]) {
        let mut tmp = [0.0f32; 64];
        // 1D IDCT along rows
        for r in 0..8 {
            let row = &coeff[r * 8..r * 8 + 8];
            for x in 0..8 {
                tmp[r * 8 + x] = row[0] * self.c[0][x]
                    + row[1] * self.c[1][x]
                    + row[2] * self.c[2][x]
                    + row[3] * self.c[3][x]
                    + row[4] * self.c[4][x]
                    + row[5] * self.c[5][x]
                    + row[6] * self.c[6][x]
                    + row[7] * self.c[7][x];
            }
        }
        // 1D IDCT along columns
        for col in 0..8 {
            for y in 0..8 {
                out[y * 8 + col] = tmp[col] * self.c[0][y]
                    + tmp[8 + col] * self.c[1][y]
                    + tmp[16 + col] * self.c[2][y]
                    + tmp[24 + col] * self.c[3][y]
                    + tmp[32 + col] * self.c[4][y]
                    + tmp[40 + col] * self.c[5][y]
                    + tmp[48 + col] * self.c[6][y]
                    + tmp[56 + col] * self.c[7][y];
            }
        }
    }
}

/// In-place orthonormal 1D Walsh-Hadamard Transform (self-inverse!) for power-of-2 length `n`.
/// Used along the 3rd dimension in BM3D Stage 1 (collaborative hard thresholding).
#[inline]
pub fn wht_1d_orthonormal(data: &mut [f32], n: usize) {
    if n <= 1 {
        return;
    }
    let mut h = 1usize;
    while h < n {
        let step = h * 2;
        let mut i = 0usize;
        while i < n {
            for j in i..i + h {
                let u = data[j];
                let v = data[j + h];
                data[j] = u + v;
                data[j + h] = u - v;
            }
            i += step;
        }
        h = step;
    }
    let inv_sqrt = 1.0 / sqrtf(n as f32);
    for v in &mut data[..n] {
        *v *= inv_sqrt;
    }
}

/// Pre-planned unitary 1D FFT/IFFT engine (powered by upstream `rustfft` crate)
/// for all power-of-2 3D patch-group depths N in {1, 2, 4, 8, 16, 32}.
pub struct GroupFftBank {
    fwd: [Arc<dyn Fft<f32>>; 6],
    inv: [Arc<dyn Fft<f32>>; 6],
    inv_sqrt: [f32; 6],
}

impl GroupFftBank {
    pub fn new() -> Self {
        let mut planner = FftPlanner::<f32>::new();
        let sizes = [1usize, 2, 4, 8, 16, 32];
        let fwd = [
            planner.plan_fft_forward(sizes[0]),
            planner.plan_fft_forward(sizes[1]),
            planner.plan_fft_forward(sizes[2]),
            planner.plan_fft_forward(sizes[3]),
            planner.plan_fft_forward(sizes[4]),
            planner.plan_fft_forward(sizes[5]),
        ];
        let inv = [
            planner.plan_fft_inverse(sizes[0]),
            planner.plan_fft_inverse(sizes[1]),
            planner.plan_fft_inverse(sizes[2]),
            planner.plan_fft_inverse(sizes[3]),
            planner.plan_fft_inverse(sizes[4]),
            planner.plan_fft_inverse(sizes[5]),
        ];
        let inv_sqrt = [
            1.0,
            1.0 / sqrtf(2.0),
            1.0 / sqrtf(4.0),
            1.0 / sqrtf(8.0),
            1.0 / sqrtf(16.0),
            1.0 / sqrtf(32.0),
        ];
        Self { fwd, inv, inv_sqrt }
    }

    #[inline]
    fn slot(n: usize) -> usize {
        match n {
            1 => 0,
            2 => 1,
            4 => 2,
            8 => 3,
            16 => 4,
            _ => 5,
        }
    }

    /// Unitary forward 1D FFT (`1/sqrt(N) * FFT(x)`) along the 3D group axis.
    #[inline]
    pub fn forward_unitary(&self, buf: &mut [Complex<f32>], n: usize) {
        if n <= 1 {
            return;
        }
        let s = Self::slot(n);
        self.fwd[s].process(&mut buf[..n]);
        let scale = self.inv_sqrt[s];
        for c in &mut buf[..n] {
            c.re *= scale;
            c.im *= scale;
        }
    }

    /// Unitary inverse 1D FFT (`1/sqrt(N) * IFFT(X)`) along the 3D group axis.
    #[inline]
    pub fn inverse_unitary(&self, buf: &mut [Complex<f32>], n: usize) {
        if n <= 1 {
            return;
        }
        let s = Self::slot(n);
        self.inv[s].process(&mut buf[..n]);
        let scale = self.inv_sqrt[s];
        for c in &mut buf[..n] {
            c.re *= scale;
            c.im *= scale;
        }
    }
}
