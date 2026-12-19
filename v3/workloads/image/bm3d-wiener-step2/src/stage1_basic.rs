//! BM3D Stage 1: Collaborative Hard-Thresholding producing the Basic Estimate.

use crate::block_match::{extract_patch, match_blocks, PatchMatch, MAX_GROUP_SIZE};
use crate::scene::{IMG_H, IMG_LEN, IMG_W};
use crate::simd_ops::{
    aggregate_patch_simd, hard_threshold_slice_simd, normalize_and_clamp_simd,
};
use crate::transforms::{wht_1d_orthonormal, Dct8Basis, PATCH_SIZE};

pub struct Stage1Stats {
    pub groups_processed: u32,
    pub total_matched_patches: u32,
    pub total_retained_coeffs: u32,
}

/// Runs full BM3D Stage 1 (block matching on noisy image -> 2D DCT + 1D WHT ->
/// collaborative hard-thresholding -> inverse 3D transform -> Kaiser aggregation)
/// to produce the Stage-1 Basic Estimate needed by Stage 2.
pub fn run_stage1_basic(
    noisy: &[f32],
    sigma: f32,
    dct: &Dct8Basis,
    kaiser: &[f32; 64],
) -> (Vec<f32>, Stage1Stats) {
    let mut num_buf = vec![0.0f32; IMG_LEN];
    let mut den_buf = vec![0.0f32; IMG_LEN];

    let max_x = IMG_W - PATCH_SIZE;
    let max_y = IMG_H - PATCH_SIZE;
    let step = 3usize;
    let n1_max = 16usize;
    // Standard BM3D Stage-1 parameters: tau_match = 2500/64*... -> ~3*sigma^2 + 1200/64
    let tau_match_per_px = 2.6 * sigma * sigma + 300.0;
    let lambda_3d = 2.7 * sigma;
    let sigma_sq = sigma * sigma;

    let mut matches = [PatchMatch { x: 0, y: 0, dist_sq: 0.0 }; MAX_GROUP_SIZE];
    let mut stack_dct = [[0.0f32; 64]; 16];
    let mut col_1d = [0.0f32; 16];
    let mut raw_patch = [0.0f32; 64];
    let mut recon_patch = [0.0f32; 64];

    let mut stats = Stage1Stats {
        groups_processed: 0,
        total_matched_patches: 0,
        total_retained_coeffs: 0,
    };

    // Cover every reference block at stride 3, always including right & bottom borders
    let mut ry = 0usize;
    loop {
        let mut rx = 0usize;
        loop {
            let group_n = match_blocks(noisy, rx, ry, n1_max, tau_match_per_px, &mut matches);
            stats.groups_processed += 1;
            stats.total_matched_patches += group_n as u32;

            // 1. Forward 2D DCT-II on every matched patch in the 3D group
            for k in 0..group_n {
                let m = matches[k];
                extract_patch(noisy, m.x as usize, m.y as usize, &mut raw_patch);
                dct.forward_2d(&raw_patch, &mut stack_dct[k]);
            }

            // 2. Forward 1D orthonormal WHT along the 3rd (group) dimension
            if group_n > 1 {
                for bin in 0..64 {
                    for k in 0..group_n {
                        col_1d[k] = stack_dct[k][bin];
                    }
                    wht_1d_orthonormal(&mut col_1d, group_n);
                    for k in 0..group_n {
                        stack_dct[k][bin] = col_1d[k];
                    }
                }
            }

            // 3. Collaborative Hard-Thresholding (preserving DC bin (0,0,0))
            let mut n_har = 0u32;
            for k in 0..group_n {
                n_har += hard_threshold_slice_simd(&mut stack_dct[k], lambda_3d, k == 0);
            }
            if n_har == 0 {
                n_har = 1;
            }
            stats.total_retained_coeffs += n_har;

            // 4. Inverse 1D WHT along the 3rd dimension
            if group_n > 1 {
                for bin in 0..64 {
                    for k in 0..group_n {
                        col_1d[k] = stack_dct[k][bin];
                    }
                    wht_1d_orthonormal(&mut col_1d, group_n);
                    for k in 0..group_n {
                        stack_dct[k][bin] = col_1d[k];
                    }
                }
            }

            // 5. Inverse 2D IDCT-II + Kaiser-weighted collaborative aggregation
            let group_weight = 1.0 / (sigma_sq * (n_har as f32));
            for k in 0..group_n {
                dct.inverse_2d(&stack_dct[k], &mut recon_patch);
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

    let mut basic = vec![0.0f32; IMG_LEN];
    normalize_and_clamp_simd(&num_buf, &den_buf, noisy, &mut basic);
    (basic, stats)
}
