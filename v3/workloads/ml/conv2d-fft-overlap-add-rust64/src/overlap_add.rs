use alloc::vec;
use alloc::vec::Vec;
use microfft::Complex32;

use crate::fft2d::{complex_mac_2d, fft2d_32, ifft2d_32, FFT_N, FFT_N2};
use crate::spatial_ref::KERNEL_K;

/// Input tile dimension chosen so TILE_N + KERNEL_K - 1 == FFT_N (22 + 11 - 1 = 32),
/// avoiding all circular wraparound aliasing.
pub const TILE_N: usize = FFT_N - KERNEL_K + 1;

pub struct FilterBankSpectrum {
    pub in_ch: usize,
    pub out_ch: usize,
    /// Stored as [out_ch * in_ch][FFT_N2]
    pub spectra: Vec<[Complex32; FFT_N2]>,
}

impl FilterBankSpectrum {
    pub fn from_spatial_kernels(weights: &[f32], in_ch: usize, out_ch: usize) -> Self {
        let total = out_ch * in_ch;
        let mut spectra = Vec::with_capacity(total);
        let mut col_buf = [Complex32::new(0.0, 0.0); FFT_N];

        for idx in 0..total {
            let mut grid = [Complex32::new(0.0, 0.0); FFT_N2];
            let k_base = idx * KERNEL_K * KERNEL_K;
            for ky in 0..KERNEL_K {
                for kx in 0..KERNEL_K {
                    grid[ky * FFT_N + kx] = Complex32::new(weights[k_base + ky * KERNEL_K + kx], 0.0);
                }
            }
            fft2d_32(&mut grid, &mut col_buf);
            spectra.push(grid);
        }

        Self {
            in_ch,
            out_ch,
            spectra,
        }
    }
}

/// Computes full 2D linear convolution via 2D FFT Overlap-Add over a grid of 22x22 tiles
/// padded to 32x32 complex spectra.
pub fn conv2d_fft_ola_full(
    input: &[f32],
    bank: &FilterBankSpectrum,
    h: usize,
    w: usize,
) -> Vec<f32> {
    let in_ch = bank.in_ch;
    let out_ch = bank.out_ch;
    let out_h = h + KERNEL_K - 1;
    let out_w = w + KERNEL_K - 1;
    let mut out_full = vec![0.0f32; out_ch * out_h * out_w];

    let tiles_y = (h + TILE_N - 1) / TILE_N;
    let tiles_x = (w + TILE_N - 1) / TILE_N;

    let mut in_specs = vec![[Complex32::new(0.0, 0.0); FFT_N2]; in_ch];
    let mut out_specs = vec![[Complex32::new(0.0, 0.0); FFT_N2]; out_ch];
    let mut col_buf = [Complex32::new(0.0, 0.0); FFT_N];

    for ty in 0..tiles_y {
        let y0 = ty * TILE_N;
        let tile_h = TILE_N.min(h - y0);
        for tx in 0..tiles_x {
            let x0 = tx * TILE_N;
            let tile_w = TILE_N.min(w - x0);

            // 1. Forward 2D FFT of each zero-padded input tile
            for ic in 0..in_ch {
                let spec = &mut in_specs[ic];
                spec.fill(Complex32::new(0.0, 0.0));
                let in_base = ic * h * w;
                for dy in 0..tile_h {
                    let src_row = in_base + (y0 + dy) * w + x0;
                    let dst_row = dy * FFT_N;
                    for dx in 0..tile_w {
                        spec[dst_row + dx].re = input[src_row + dx];
                    }
                }
                fft2d_32(spec, &mut col_buf);
            }

            // 2. Spectral pointwise MAC across input channels for each output channel
            for oc in 0..out_ch {
                let out_spec = &mut out_specs[oc];
                out_spec.fill(Complex32::new(0.0, 0.0));
                for ic in 0..in_ch {
                    let filt = &bank.spectra[oc * in_ch + ic];
                    complex_mac_2d(out_spec, &in_specs[ic], filt);
                }

                // 3. Inverse 2D FFT and overlap-add into output canvas
                ifft2d_32(out_spec, &mut col_buf);

                let out_base = oc * out_h * out_w;
                let max_dy = (tile_h + KERNEL_K - 1).min(out_h - y0);
                let max_dx = (tile_w + KERNEL_K - 1).min(out_w - x0);
                for dy in 0..max_dy {
                    let dst_row = out_base + (y0 + dy) * out_w + x0;
                    let src_row = dy * FFT_N;
                    for dx in 0..max_dx {
                        out_full[dst_row + dx] += out_spec[src_row + dx].re;
                    }
                }
            }
        }
    }

    out_full
}

/// Crops centered 'same' output (H x W), adds bias, applies GELU approximation,
/// and optionally downsamples with 2x2 max pooling.
pub fn crop_bias_gelu_pool2x2(
    out_full: &[f32],
    bias: &[f32],
    out_ch: usize,
    h: usize,
    w: usize,
    do_pool: bool,
) -> (Vec<f32>, usize, usize) {
    let out_h = h + KERNEL_K - 1;
    let out_w = w + KERNEL_K - 1;
    let pad = KERNEL_K / 2;

    let mut same_act = vec![0.0f32; out_ch * h * w];
    for oc in 0..out_ch {
        let b = bias[oc];
        let src_base = oc * out_h * out_w;
        let dst_base = oc * h * w;
        for y in 0..h {
            for x in 0..w {
                let v = out_full[src_base + (y + pad) * out_w + (x + pad)] + b;
                // Smooth GELU activation via tanh approximation
                let vf = v as f64;
                let inner = 0.7978845608028654 * (vf + 0.044715 * vf * vf * vf);
                let g = 0.5 * vf * (1.0 + libm::tanh(inner));
                same_act[dst_base + y * w + x] = g as f32;
            }
        }
    }

    if !do_pool {
        return (same_act, h, w);
    }

    let ph = h / 2;
    let pw = w / 2;
    let mut pooled = vec![0.0f32; out_ch * ph * pw];
    for oc in 0..out_ch {
        let src_base = oc * h * w;
        let dst_base = oc * ph * pw;
        for y in 0..ph {
            let y2 = y * 2;
            for x in 0..pw {
                let x2 = x * 2;
                let a = same_act[src_base + y2 * w + x2];
                let b = same_act[src_base + y2 * w + x2 + 1];
                let c = same_act[src_base + (y2 + 1) * w + x2];
                let d = same_act[src_base + (y2 + 1) * w + x2 + 1];
                pooled[dst_base + y * pw + x] = a.max(b).max(c).max(d);
            }
        }
    }

    (pooled, ph, pw)
}
