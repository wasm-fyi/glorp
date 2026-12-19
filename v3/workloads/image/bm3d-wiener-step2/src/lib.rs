//! Full BM3D Stage-1 + Stage-2 Collaborative Empirical Wiener Denoiser (Wasm 3.0).
//!
//! Pure, zero-import, 100% deterministic and idempotent benchmark exporting `benchmark() -> u64`.

mod block_match;
mod metrics;
mod scene;
mod simd_ops;
mod stage1_basic;
mod stage2_wiener;
mod transforms;

use crate::metrics::{build_kaiser_2d, compute_psnr, compute_ssim};
use crate::scene::{generate_bm3d_scene, IMG_LEN, NOISE_SIGMA};
use crate::simd_ops::quantize_and_energy_relaxed_simd;
use crate::stage1_basic::run_stage1_basic;
use crate::stage2_wiener::run_stage2_wiener;
use crate::transforms::{Dct8Basis, GroupFftBank};
use xxhash_rust::xxh3::xxh3_64;

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    // 1. Synthesize clean 64x64 texture-rich ground truth + AWGN noisy image (sigma = 20)
    let (clean, noisy) = generate_bm3d_scene(0x424D_3344_5749_454E);

    // 2. Initialize orthonormal 8x8 DCT-II basis, unitary RustFFT group planner, and 2D Kaiser window
    let dct = Dct8Basis::new();
    let fft_bank = GroupFftBank::new();
    let kaiser = build_kaiser_2d(2.0);

    // 3. BM3D Stage 1: Collaborative Hard-Thresholding -> Basic Estimate
    let (basic, st1) = run_stage1_basic(&noisy, NOISE_SIGMA, &dct, &kaiser);

    // 4. BM3D Stage 2: Full Collaborative Empirical Wiener Filtering
    let (wiener, st2) = run_stage2_wiener(&basic, &noisy, NOISE_SIGMA, &dct, &fft_bank, &kaiser);

    // 5. Evaluate objective denoising quality (PSNR & SSIM)
    let psnr_noisy = compute_psnr(&clean, &noisy);
    let psnr_s1 = compute_psnr(&clean, &basic);
    let psnr_s2 = compute_psnr(&clean, &wiener);
    let ssim_s2 = compute_ssim(&clean, &wiener);

    // Loud self-check: Stage 2 MUST significantly outperform noisy input and beat Stage 1!
    if !(psnr_s1 > psnr_noisy + 3.0 && psnr_s2 >= psnr_s1) {
        let p0 = (psnr_noisy * 100.0) as u64;
        let p1 = (psnr_s1 * 100.0) as u64;
        let p2 = (psnr_s2 * 100.0) as u64;
        return 0xDEAD_0000_0000_0000u64 | ((p0 & 0xFFFF) << 32) | ((p1 & 0xFFFF) << 16) | (p2 & 0xFFFF);
    }

    // 6. Quantize Stage-1 & Stage-2 outputs via Wasm 3.0 relaxed-simd & hash with XXH3-64
    let mut basic_u8 = vec![0u8; IMG_LEN];
    let mut wiener_u8 = vec![0u8; IMG_LEN];
    let e1 = quantize_and_energy_relaxed_simd(&basic, &mut basic_u8);
    let e2 = quantize_and_energy_relaxed_simd(&wiener, &mut wiener_u8);

    let h_basic = xxh3_64(&basic_u8);
    let h_wiener = xxh3_64(&wiener_u8);

    let mut summary = [0u8; 64];
    summary[0..8].copy_from_slice(&h_basic.to_le_bytes());
    summary[8..16].copy_from_slice(&h_wiener.to_le_bytes());
    summary[16..20].copy_from_slice(&e1.to_le_bytes());
    summary[20..24].copy_from_slice(&e2.to_le_bytes());
    summary[24..28].copy_from_slice(&st1.total_matched_patches.to_le_bytes());
    summary[28..32].copy_from_slice(&st1.total_retained_coeffs.to_le_bytes());
    summary[32..36].copy_from_slice(&st2.total_matched_patches.to_le_bytes());
    summary[36..44].copy_from_slice(&st2.spectral_bins_filtered.to_le_bytes());
    summary[44..52].copy_from_slice(&st2.total_wiener_energy_q16.to_le_bytes());
    summary[52..56].copy_from_slice(&((psnr_s1 * 100.0) as u32).to_le_bytes());
    summary[56..60].copy_from_slice(&((psnr_s2 * 100.0) as u32).to_le_bytes());
    summary[60..64].copy_from_slice(&((ssim_s2 * 10000.0) as u32).to_le_bytes());

    xxh3_64(&summary)
}
