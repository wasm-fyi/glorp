extern crate alloc;

use alloc::vec;
use alloc::vec::Vec;
use core::arch::wasm32::*;
use crate::rng::{NEIGHBOR_OFFSETS, Xorshift64};
use crate::scene::{FrameRgb, HEIGHT, PIXELS, WIDTH};

pub const NUM_SAMPLES: usize = 20;
pub const RADIUS_THRESH: u8 = 22;
pub const MIN_MATCHES: u8 = 2;
pub const SUBSAMPLE_PHI: u32 = 16;

/// Planar 20-sample-per-pixel background reservoir for SIMD128 vectorization:
/// `samples_r[s][pix]` stores sample `s` (0..20) for pixel `pix`.
pub struct VibeModel {
    samples_r: Vec<u8>, // NUM_SAMPLES * PIXELS
    samples_g: Vec<u8>,
    samples_b: Vec<u8>,
    pub fg_mask: Vec<u8>,
    pub filtered_mask: Vec<u8>,
}

pub struct SilhouetteStats {
    pub fg_pixels: u32,
    pub bbox_x0: u16,
    pub bbox_y0: u16,
    pub bbox_x1: u16,
    pub bbox_y1: u16,
    pub centroid_x: u32,
    pub centroid_y: u32,
}

impl VibeModel {
    pub fn new() -> Self {
        Self {
            samples_r: vec![0u8; NUM_SAMPLES * PIXELS],
            samples_g: vec![0u8; NUM_SAMPLES * PIXELS],
            samples_b: vec![0u8; NUM_SAMPLES * PIXELS],
            fg_mask: vec![0u8; PIXELS],
            filtered_mask: vec![0u8; PIXELS],
        }
    }

    /// Initialize each pixel's 20-sample reservoir by randomly sampling from its 3x3 neighborhood.
    pub fn initialize(&mut self, first: &FrameRgb, rng: &mut Xorshift64) {
        for y in 0..HEIGHT {
            for x in 0..WIDTH {
                let dst_idx = y * WIDTH + x;
                for s in 0..NUM_SAMPLES {
                    let k = rng.next_bounded(8);
                    let (dx, dy) = NEIGHBOR_OFFSETS[k];
                    let nx = (x as isize + dx).clamp(0, (WIDTH - 1) as isize) as usize;
                    let ny = (y as isize + dy).clamp(0, (HEIGHT - 1) as isize) as usize;
                    let src_idx = ny * WIDTH + nx;
                    let slot = s * PIXELS + dst_idx;
                    self.samples_r[slot] = first.r[src_idx];
                    self.samples_g[slot] = first.g[src_idx];
                    self.samples_b[slot] = first.b[src_idx];
                }
            }
        }
    }

    /// Classify pixels as background (0x00) or foreground (0xFF) via SIMD128 consensus
    /// over the 20-sample background reservoir, then randomly update pixel & neighbor pools.
    pub fn process_frame(&mut self, frame: &FrameRgb, rng: &mut Xorshift64) -> SilhouetteStats {
        let thresh_vec = u8x16_splat(RADIUS_THRESH);
        let min_vec = u8x16_splat(MIN_MATCHES);
        let ones = u8x16_splat(1);

        // 1. SIMD128 16-pixel-at-a-time consensus check across 20 sample planes
        let mut p = 0usize;
        while p + 16 <= PIXELS {
            let cur_r = unsafe { v128_load(frame.r.as_ptr().add(p) as *const v128) };
            let cur_g = unsafe { v128_load(frame.g.as_ptr().add(p) as *const v128) };
            let cur_b = unsafe { v128_load(frame.b.as_ptr().add(p) as *const v128) };

            let mut matches = u8x16_splat(0);
            for s in 0..NUM_SAMPLES {
                let off = s * PIXELS + p;
                let sr = unsafe { v128_load(self.samples_r.as_ptr().add(off) as *const v128) };
                let sg = unsafe { v128_load(self.samples_g.as_ptr().add(off) as *const v128) };
                let sb = unsafe { v128_load(self.samples_b.as_ptr().add(off) as *const v128) };

                // |cur - samp| = sub_sat(cur, samp) | sub_sat(samp, cur)
                let dr = v128_or(u8x16_sub_sat(cur_r, sr), u8x16_sub_sat(sr, cur_r));
                let dg = v128_or(u8x16_sub_sat(cur_g, sg), u8x16_sub_sat(sg, cur_g));
                let db = v128_or(u8x16_sub_sat(cur_b, sb), u8x16_sub_sat(sb, cur_b));

                let max_d = u8x16_max(dr, u8x16_max(dg, db));
                let hit_mask = u8x16_le(max_d, thresh_vec);
                matches = u8x16_add_sat(matches, v128_and(hit_mask, ones));

                // Early exit once all 16 lanes have reached MIN_MATCHES
                if u8x16_all_true(u8x16_ge(matches, min_vec)) {
                    break;
                }
            }

            // Foreground if matches < MIN_MATCHES
            let fg_vec = u8x16_lt(matches, min_vec);
            unsafe { v128_store(self.fg_mask.as_mut_ptr().add(p) as *mut v128, fg_vec) };
            p += 16;
        }

        // Scalar tail (if PIXELS not multiple of 16)
        while p < PIXELS {
            let cr = frame.r[p];
            let cg = frame.g[p];
            let cb = frame.b[p];
            let mut m = 0u8;
            for s in 0..NUM_SAMPLES {
                let off = s * PIXELS + p;
                let dr = cr.abs_diff(self.samples_r[off]);
                let dg = cg.abs_diff(self.samples_g[off]);
                let db = cb.abs_diff(self.samples_b[off]);
                if dr.max(dg).max(db) <= RADIUS_THRESH {
                    m += 1;
                    if m >= MIN_MATCHES {
                        break;
                    }
                }
            }
            self.fg_mask[p] = if m < MIN_MATCHES { 0xFF } else { 0x00 };
            p += 1;
        }

        // 2. Conservative background update with 1/phi subsampling + neighbor diffusion
        for y in 0..HEIGHT {
            let row = y * WIDTH;
            for x in 0..WIDTH {
                let idx = row + x;
                if self.fg_mask[idx] != 0 {
                    continue;
                }
                let r = frame.r[idx];
                let g = frame.g[idx];
                let b = frame.b[idx];

                // Update own reservoir with probability 1/SUBSAMPLE_PHI
                if (rng.next_u32() % SUBSAMPLE_PHI) == 0 {
                    let s = rng.next_bounded(NUM_SAMPLES as u32);
                    let slot = s * PIXELS + idx;
                    self.samples_r[slot] = r;
                    self.samples_g[slot] = g;
                    self.samples_b[slot] = b;
                }

                // Update random 8-connected neighbor reservoir with probability 1/SUBSAMPLE_PHI
                if (rng.next_u32() % SUBSAMPLE_PHI) == 0 {
                    let k = rng.next_bounded(8);
                    let (dx, dy) = NEIGHBOR_OFFSETS[k];
                    let nx = (x as isize + dx).clamp(0, (WIDTH - 1) as isize) as usize;
                    let ny = (y as isize + dy).clamp(0, (HEIGHT - 1) as isize) as usize;
                    let n_idx = ny * WIDTH + nx;
                    let s = rng.next_bounded(NUM_SAMPLES as u32);
                    let slot = s * PIXELS + n_idx;
                    self.samples_r[slot] = r;
                    self.samples_g[slot] = g;
                    self.samples_b[slot] = b;
                }
            }
        }

        // 3. 3x3 majority morphological smoothing over fg_mask -> filtered_mask
        self.filtered_mask.fill(0);
        let mut fg_pixels = 0u32;
        let mut sum_x = 0u64;
        let mut sum_y = 0u64;
        let mut bx0 = WIDTH as u16;
        let mut by0 = HEIGHT as u16;
        let mut bx1 = 0u16;
        let mut by1 = 0u16;

        for y in 1..(HEIGHT - 1) {
            let r_prev = (y - 1) * WIDTH;
            let r_curr = y * WIDTH;
            let r_next = (y + 1) * WIDTH;
            for x in 1..(WIDTH - 1) {
                let cnt = ((self.fg_mask[r_prev + x - 1] & 1)
                    + (self.fg_mask[r_prev + x] & 1)
                    + (self.fg_mask[r_prev + x + 1] & 1)
                    + (self.fg_mask[r_curr + x - 1] & 1)
                    + (self.fg_mask[r_curr + x] & 1)
                    + (self.fg_mask[r_curr + x + 1] & 1)
                    + (self.fg_mask[r_next + x - 1] & 1)
                    + (self.fg_mask[r_next + x] & 1)
                    + (self.fg_mask[r_next + x + 1] & 1)) as u8;
                if cnt >= 5 {
                    self.filtered_mask[r_curr + x] = 0xFF;
                    fg_pixels += 1;
                    sum_x += x as u64;
                    sum_y += y as u64;
                    let ux = x as u16;
                    let uy = y as u16;
                    if ux < bx0 { bx0 = ux; }
                    if ux > bx1 { bx1 = ux; }
                    if uy < by0 { by0 = uy; }
                    if uy > by1 { by1 = uy; }
                }
            }
        }

        let (cx, cy) = if fg_pixels > 0 {
            ((sum_x / fg_pixels as u64) as u32, (sum_y / fg_pixels as u64) as u32)
        } else {
            (0, 0)
        };

        SilhouetteStats {
            fg_pixels,
            bbox_x0: bx0,
            bbox_y0: by0,
            bbox_x1: bx1,
            bbox_y1: by1,
            centroid_x: cx,
            centroid_y: cy,
        }
    }
}
