//! BM3D Stage 2: Full Collaborative Empirical Wiener Filtering.
//!
//! Uses the Stage-1 Basic Estimate for clean non-local block matching AND
//! empirical 3D spectral power estimation `|T_3D(G_basic)|^2`, computing
//! optimal Wiener shrinkage weights `W = |B|^2 / (|B|^2 + sigma^2)` applied
//! to the noisy 3D patch group in the unitary (2D DCT-II + 1D RustFFT) domain.

use crate::block_match::{extract_patch, match_blocks, PatchMatch, MAX_GROUP_SIZE};
use crate::scene::{IMG_H, IMG_LEN, IMG_W};
use crate::simd_ops::{aggregate_patch_simd, normalize_and_clamp_simd};
use crate::transforms::{Dct8Basis, GroupFftBank, PATCH_SIZE};
use num_complex::Complex;

pub struct Stage2Stats {
    pub groups_processed: u32,
    pub total_matched_patches: u32,
    pub total_wiener_energy_q16: u64,
    pub spectral_bins_filtered: u64,
}

/// Executes complete BM3D Step-2 Collaborative Empirical Wiener Denoising.
pub fn run_stage2_wiener(
    basic: &[f32],
    noisy: &[f32],
    sigma: f32,
    dct: &Dct8Basis,
    fft_bank: &GroupFftBank,
    kaiser: &[f32; 64],
) -> (Vec<f32>, Stage2Stats) {
    let mut num_buf = vec![0.0f32; IMG_LEN];
    let mut den_buf = vec![0.0f32; IMG_LEN];

    let max_x = IMG_W - PATCH_SIZE;
    let max_y = IMG_H - PATCH_SIZE;
    let step = 3usize;
    let n2_max = 32usize;
    // Stage 2 uses a tighter matching threshold on the clean basic estimate
    let tau_match_wie_per_px = 0.65 * sigma * sigma + 110.0;
    let sigma_sq = sigma * sigma;

    let mut matches = [PatchMatch { x: 0, y: 0, dist_sq: 0.0 }; MAX_GROUP_SIZE];
    let mut basic_dct = [[0.0f32; 64]; MAX_GROUP_SIZE];
    let mut noisy_dct = [[0.0f32; 64]; MAX_GROUP_SIZE];

    let mut fft_basic = [Complex::new(0.0f32, 0.0f32); MAX_GROUP_SIZE];
    let mut fft_noisy = [Complex::new(0.0f32, 0.0f32); MAX_GROUP_SIZE];

    let mut raw_patch = [0.0f32; 64];
    let mut recon_patch = [0.0f32; 64];

    let mut stats = Stage2Stats {
        groups_processed: 0,
        total_matched_patches: 0,
        total_wiener_energy_q16: 0,
        spectral_bins_filtered: 0,
    };

    let mut ry = 0usize;
    loop {
        let mut rx = 0usize;
        loop {
            // 1. Block matching strictly on the clean Stage-1 Basic Estimate
            let group_n = match_blocks(basic, rx, ry, n2_max, tau_match_wie_per_px, &mut matches);
            stats.groups_processed += 1;
            stats.total_matched_patches += group_n as u32;

            // 2. Build aligned 3D stacks (Basic Estimate + Noisy) and apply 2D DCT-II
            for k in 0..group_n {
                let m = matches[k];
                let mx = m.x as usize;
                let my = m.y as usize;

                extract_patch(basic, mx, my, &mut raw_patch);
                dct.forward_2d(&raw_patch, &mut basic_dct[k]);

                extract_patch(noisy, mx, my, &mut raw_patch);
                dct.forward_2d(&raw_patch, &mut noisy_dct[k]);
            }

            // 3. Collaborative 1D unitary RustFFT along 3rd dimension + Empirical Wiener Shrinkage
            let mut wiener_weight_sq_sum = 0.0f32;

            for bin in 0..64 {
                for k in 0..group_n {
                    fft_basic[k] = Complex::new(basic_dct[k][bin], 0.0);
                    fft_noisy[k] = Complex::new(noisy_dct[k][bin], 0.0);
                }

                // Forward unitary 1D FFT via upstream `rustfft`
                fft_bank.forward_unitary(&mut fft_basic, group_n);
                fft_bank.forward_unitary(&mut fft_noisy, group_n);

                // Empirical spectral Wiener filter per 3D frequency bin:
                //   W(u,v,k) = |B(u,v,k)|^2 / (|B(u,v,k)|^2 + sigma^2)
                for k in 0..group_n {
                    let b = fft_basic[k];
                    let power = b.re * b.re + b.im * b.im;
                    let w = if bin == 0 && k == 0 {
                        // Preserve 3D DC energy with gentle shrinkage
                        power / (power + 0.1 * sigma_sq)
                    } else {
                        power / (power + sigma_sq)
                    };
                    fft_noisy[k].re *= w;
                    fft_noisy[k].im *= w;
                    wiener_weight_sq_sum += w * w;
                }
                stats.spectral_bins_filtered += group_n as u64;

                // Inverse unitary 1D FFT via upstream `rustfft`
                fft_bank.inverse_unitary(&mut fft_noisy, group_n);

                for k in 0..group_n {
                    noisy_dct[k][bin] = fft_noisy[k].re;
                }
            }

            // 4. Compute BM3D Step-2 Wiener aggregation weight w_P = 1 / (sigma^2 * sum(W^2))
            let denom = sigma_sq * wiener_weight_sq_sum.max(1.0);
            let group_weight = 1.0 / denom;
            stats.total_wiener_energy_q16 = stats
                .total_wiener_energy_q16
                .wrapping_add((wiener_weight_sq_sum * 256.0) as u64);

            // 5. Inverse 2D IDCT-II + Kaiser-windowed aggregation
            for k in 0..group_n {
                dct.inverse_2d(&noisy_dct[k], &mut recon_patch);
                let m = matches[k];
                aggregate_patch_simd(
                    &mut num_buf,
                    &mut den_buf,
                    IMG_W,
                    m.x as usize,
                    m.y as usize,
                    &recon_patch,
                    kaiser,
                    group_weight,
                );
            }

            if rx == max_x {
                break;
            }
            rx = (rx + step).min(max_x);
        }
        if ry == max_y {
            break;
        }
        ry = (ry + step).min(max_y);
    }

    let mut denoised = vec![0.0f32; IMG_LEN];
    normalize_and_clamp_simd(&num_buf, &den_buf, basic, &mut denoised);
    (denoised, stats)
}
