//! Non-local 2D patch extraction & SIMD-accelerated block matching for BM3D.

use crate::scene::{IMG_H, IMG_W};
use crate::simd_ops::patch_l2_sq_simd;
use crate::transforms::PATCH_SIZE;

pub const MAX_GROUP_SIZE: usize = 32;
pub const SEARCH_RAD: usize = 12;

#[derive(Clone, Copy)]
pub struct PatchMatch {
    pub x: u16,
    pub y: u16,
    pub dist_sq: f32,
}

#[inline]
pub fn extract_patch(img: &[f32], x: usize, y: usize, out: &mut [f32; 64]) {
    for r in 0..PATCH_SIZE {
        let src = (y + r) * IMG_W + x;
        let dst = r * PATCH_SIZE;
        out[dst..dst + PATCH_SIZE].copy_from_slice(&img[src..src + PATCH_SIZE]);
    }
}

/// Computes largest power of two <= `n` (clamped to >= 1).
#[inline]
pub fn floor_pow2(n: usize) -> usize {
    if n <= 1 {
        1
    } else {
        1usize << (usize::BITS - 1 - n.leading_zeros())
    }
}

/// Finds up to `max_k` (power-of-2) patches in the `(2*SEARCH_RAD+1)^2` neighborhood
/// around `(rx, ry)` whose mean squared distance per pixel is below `tau_match_per_px`,
/// sorted by ascending distance (reference patch is always element 0).
pub fn match_blocks(
    guide_img: &[f32],
    rx: usize,
    ry: usize,
    max_k: usize,
    tau_match_per_px: f32,
    out_matches: &mut [PatchMatch; MAX_GROUP_SIZE],
) -> usize {
    let mut ref_patch = [0.0f32; 64];
    extract_patch(guide_img, rx, ry, &mut ref_patch);

    let max_x = IMG_W - PATCH_SIZE;
    let max_y = IMG_H - PATCH_SIZE;
    let x0 = rx.saturating_sub(SEARCH_RAD);
    let y0 = ry.saturating_sub(SEARCH_RAD);
    let x1 = (rx + SEARCH_RAD).min(max_x);
    let y1 = (ry + SEARCH_RAD).min(max_y);

    let tau_sq_total = tau_match_per_px * 64.0;

    // Reference patch is always included at slot 0 with dist = 0
    out_matches[0] = PatchMatch {
        x: rx as u16,
        y: ry as u16,
        dist_sq: 0.0,
    };
    let mut count = 1usize;

    let mut cand_patch = [0.0f32; 64];

    // Search neighborhood (stride 2 on large radius for authentic fast BM3D search,
    // always checking immediate +-3 neighborhood at stride 1!)
    let mut cy = y0;
    while cy <= y1 {
        let near_y = cy.abs_diff(ry) <= 3;
        let mut cx = x0;
        while cx <= x1 {
            if cx != rx || cy != ry {
                let near_x = cx.abs_diff(rx) <= 3;
                let step_hit = near_x && near_y || ((cx & 1) == (rx & 1) && (cy & 1) == (ry & 1));
                if step_hit {
                    extract_patch(guide_img, cx, cy, &mut cand_patch);
                    let d2 = patch_l2_sq_simd(&ref_patch, &cand_patch);
                    if d2 <= tau_sq_total {
                        let m = PatchMatch {
                            x: cx as u16,
                            y: cy as u16,
                            dist_sq: d2,
                        };
                        if count < max_k {
                            // Insertion sort into sorted top-K buffer
                            let mut pos = count;
                            while pos > 1 && out_matches[pos - 1].dist_sq > d2 {
                                out_matches[pos] = out_matches[pos - 1];
                                pos -= 1;
                            }
                            out_matches[pos] = m;
                            count += 1;
                        } else if d2 < out_matches[max_k - 1].dist_sq {
                            let mut pos = max_k - 1;
                            while pos > 1 && out_matches[pos - 1].dist_sq > d2 {
                                out_matches[pos] = out_matches[pos - 1];
                                pos -= 1;
                            }
                            out_matches[pos] = m;
                        }
                    }
                }
            }
            cx += 1;
        }
        cy += 1;
    }

    floor_pow2(count.min(max_k))
}
