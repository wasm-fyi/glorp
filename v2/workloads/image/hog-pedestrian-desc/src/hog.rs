use core::arch::wasm32::*;
use crate::scene::{HEIGHT, PIXELS, WIDTH};

pub const CELL_SIZE: usize = 8;
pub const CELLS_X: usize = WIDTH / CELL_SIZE; // 8
pub const CELLS_Y: usize = HEIGHT / CELL_SIZE; // 16
pub const BINS: usize = 9;
pub const BLOCK_CELLS: usize = 2;
pub const BLOCKS_X: usize = CELLS_X - BLOCK_CELLS + 1; // 7
pub const BLOCKS_Y: usize = CELLS_Y - BLOCK_CELLS + 1; // 15
pub const BLOCK_DIM: usize = BLOCK_CELLS * BLOCK_CELLS * BINS; // 36
pub const DESC_LEN: usize = BLOCKS_X * BLOCKS_Y * BLOCK_DIM; // 3780

pub struct HogWorkspace {
    pub gx: [f32; PIXELS],
    pub gy: [f32; PIXELS],
    pub mag: [f32; PIXELS],
    pub bin_lo: [u8; PIXELS],
    pub w_lo: [f32; PIXELS],
    pub w_hi: [f32; PIXELS],
    pub cells: [f32; CELLS_Y * CELLS_X * BINS],
    pub descriptor: [f32; DESC_LEN],
}

impl HogWorkspace {
    pub const fn new() -> Self {
        Self {
            gx: [0.0; PIXELS],
            gy: [0.0; PIXELS],
            mag: [0.0; PIXELS],
            bin_lo: [0; PIXELS],
            w_lo: [0.0; PIXELS],
            w_hi: [0.0; PIXELS],
            cells: [0.0; CELLS_Y * CELLS_X * BINS],
            descriptor: [0.0; DESC_LEN],
        }
    }
}

/// Compute centered finite-difference gradients [-1, 0, +1] and gradient magnitude using SIMD128.
pub unsafe fn compute_gradients_simd(img: &[f32; PIXELS], ws: &mut HogWorkspace) {
    // Border rows/cols use one-sided differences; interior uses 4-wide SIMD128 centered diff
    for y in 0..HEIGHT {
        let row = y * WIDTH;
        let y_prev = if y == 0 { 0 } else { y - 1 };
        let y_next = if y + 1 >= HEIGHT { HEIGHT - 1 } else { y + 1 };
        let row_prev = y_prev * WIDTH;
        let row_next = y_next * WIDTH;

        // Left border pixel x = 0
        let gx0 = img[row + 1] - img[row];
        let gy0 = img[row_next] - img[row_prev];
        ws.gx[row] = gx0;
        ws.gy[row] = gy0;
        ws.mag[row] = libm::sqrtf(gx0 * gx0 + gy0 * gy0);

        // Interior pixels x = 1..WIDTH-3 in chunks of 4 via SIMD128
        let mut x = 1usize;
        while x + 4 <= WIDTH - 1 {
            let r_plus = v128_load(img.as_ptr().add(row + x + 1) as *const v128);
            let r_minus = v128_load(img.as_ptr().add(row + x - 1) as *const v128);
            let dx = f32x4_sub(r_plus, r_minus);

            let c_plus = v128_load(img.as_ptr().add(row_next + x) as *const v128);
            let c_minus = v128_load(img.as_ptr().add(row_prev + x) as *const v128);
            let dy = f32x4_sub(c_plus, c_minus);

            let m2 = f32x4_add(f32x4_mul(dx, dx), f32x4_mul(dy, dy));
            let m = f32x4_sqrt(m2);

            v128_store(ws.gx.as_mut_ptr().add(row + x) as *mut v128, dx);
            v128_store(ws.gy.as_mut_ptr().add(row + x) as *mut v128, dy);
            v128_store(ws.mag.as_mut_ptr().add(row + x) as *mut v128, m);
            x += 4;
        }

        while x < WIDTH {
            let xr = if x + 1 >= WIDTH { WIDTH - 1 } else { x + 1 };
            let xl = x - 1;
            let gx = img[row + xr] - img[row + xl];
            let gy = img[row_next + x] - img[row_prev + x];
            ws.gx[row + x] = gx;
            ws.gy[row + x] = gy;
            ws.mag[row + x] = libm::sqrtf(gx * gx + gy * gy);
            x += 1;
        }
    }
}

/// Compute unsigned orientation [0, pi) and bilinear orientation bin weights for all pixels.
pub fn compute_orientation_bins(ws: &mut HogWorkspace) {
    let pi = core::f32::consts::PI;
    let bin_scale = (BINS as f32) / pi; // 9 / pi

    for i in 0..PIXELS {
        let mut angle = libm::atan2f(ws.gy[i], ws.gx[i]);
        if angle < 0.0 {
            angle += pi;
        }
        if angle >= pi {
            angle -= pi;
        }
        // Center bin b at (b + 0.5) * (pi / 9) for bilinear orientation voting
        let fbin = angle * bin_scale - 0.5;
        let b0_signed = libm::floorf(fbin) as i32;
        let frac = fbin - (b0_signed as f32);
        let b0 = ((b0_signed % (BINS as i32) + BINS as i32) % BINS as i32) as u8;
        let m = ws.mag[i];
        ws.bin_lo[i] = b0;
        ws.w_lo[i] = m * (1.0 - frac);
        ws.w_hi[i] = m * frac;
    }
}

/// Accumulate 8x8 cell histograms with spatial bilinear interpolation across neighboring cell centers.
pub fn accumulate_cells(ws: &mut HogWorkspace) {
    ws.cells.fill(0.0);

    for y in 0..HEIGHT {
        let cy_f = (y as f32 + 0.5) / (CELL_SIZE as f32) - 0.5;
        let cy0 = libm::floorf(cy_f) as i32;
        let wy1 = cy_f - (cy0 as f32);
        let wy0 = 1.0 - wy1;

        for x in 0..WIDTH {
            let idx = y * WIDTH + x;
            let b0 = ws.bin_lo[idx] as usize;
            let b1 = if b0 + 1 == BINS { 0 } else { b0 + 1 };
            let wl = ws.w_lo[idx];
            let wh = ws.w_hi[idx];

            let cx_f = (x as f32 + 0.5) / (CELL_SIZE as f32) - 0.5;
            let cx0 = libm::floorf(cx_f) as i32;
            let wx1 = cx_f - (cx0 as f32);
            let wx0 = 1.0 - wx1;

            let ys = [(cy0, wy0), (cy0 + 1, wy1)];
            let xs = [(cx0, wx0), (cx0 + 1, wx1)];

            for &(cy, wy) in &ys {
                if cy < 0 || cy >= CELLS_Y as i32 {
                    continue;
                }
                for &(cx, wx) in &xs {
                    if cx < 0 || cx >= CELLS_X as i32 {
                        continue;
                    }
                    let spatial_w = wy * wx;
                    let base = ((cy as usize) * CELLS_X + (cx as usize)) * BINS;
                    ws.cells[base + b0] += wl * spatial_w;
                    ws.cells[base + b1] += wh * spatial_w;
                }
            }
        }
    }
}

/// Assemble 2x2 cell blocks (36D each) and apply Dalal-Triggs L2-Hys normalization via SIMD128.
pub unsafe fn normalize_blocks_l2_hys_simd(ws: &mut HogWorkspace) {
    let eps2 = f32x4_splat(1e-5f32);
    let clip = f32x4_splat(0.2f32);

    for by in 0..BLOCKS_Y {
        for bx in 0..BLOCKS_X {
            let out_base = (by * BLOCKS_X + bx) * BLOCK_DIM;
            let dst = &mut ws.descriptor[out_base..out_base + BLOCK_DIM];

            // Gather 4 cells (each 9 floats -> 36 floats total)
            let mut k = 0usize;
            for dy in 0..2 {
                for dx in 0..2 {
                    let cbase = ((by + dy) * CELLS_X + (bx + dx)) * BINS;
                    for b in 0..BINS {
                        dst[k] = ws.cells[cbase + b];
                        k += 1;
                    }
                }
            }

            // Pass 1: compute L2 norm^2 across 36 floats (9 SIMD lanes of 4)
            let mut acc = f32x4_splat(0.0);
            for i in 0..9 {
                let v = v128_load(dst.as_ptr().add(i * 4) as *const v128);
                acc = f32x4_add(acc, f32x4_mul(v, v));
            }
            let sum2 = f32x4_extract_lane::<0>(acc)
                + f32x4_extract_lane::<1>(acc)
                + f32x4_extract_lane::<2>(acc)
                + f32x4_extract_lane::<3>(acc);
            let inv_norm1 = f32x4_splat(1.0 / libm::sqrtf(sum2 + f32x4_extract_lane::<0>(eps2)));

            // Normalize & clip at 0.2, while accumulating second L2 norm^2
            let mut acc2 = f32x4_splat(0.0);
            for i in 0..9 {
                let v = v128_load(dst.as_ptr().add(i * 4) as *const v128);
                let norm1 = f32x4_mul(v, inv_norm1);
                let clipped = f32x4_min(norm1, clip);
                v128_store(dst.as_mut_ptr().add(i * 4) as *mut v128, clipped);
                acc2 = f32x4_add(acc2, f32x4_mul(clipped, clipped));
            }
            let sum2_hys = f32x4_extract_lane::<0>(acc2)
                + f32x4_extract_lane::<1>(acc2)
                + f32x4_extract_lane::<2>(acc2)
                + f32x4_extract_lane::<3>(acc2);
            let inv_norm2 = f32x4_splat(1.0 / libm::sqrtf(sum2_hys + f32x4_extract_lane::<0>(eps2)));

            // Pass 2: final L2 renormalization
            for i in 0..9 {
                let v = v128_load(dst.as_ptr().add(i * 4) as *const v128);
                let norm2 = f32x4_mul(v, inv_norm2);
                v128_store(dst.as_mut_ptr().add(i * 4) as *mut v128, norm2);
            }
        }
    }
}

/// Evaluate a deterministic linear SVM pedestrian score and quantize descriptor via saturating f2i.
pub unsafe fn score_and_quantize_simd(ws: &HogWorkspace, out_q: &mut [i32; DESC_LEN]) -> f32 {
    let scale = f32x4_splat(65536.0f32);
    let mut score_vec = f32x4_splat(0.0);

    for i in 0..(DESC_LEN / 4) {
        let v = v128_load(ws.descriptor.as_ptr().add(i * 4) as *const v128);
        // Synthetic calibrated linear SVM weight pattern emphasizing central torso/head blocks
        let idx = (i * 4) as f32;
        let w = f32x4(
            0.15 * libm::sinf(idx * 0.031),
            0.15 * libm::sinf((idx + 1.0) * 0.031),
            0.15 * libm::sinf((idx + 2.0) * 0.031),
            0.15 * libm::sinf((idx + 3.0) * 0.031),
        );
        score_vec = f32x4_add(score_vec, f32x4_mul(v, w));

        let q = i32x4_trunc_sat_f32x4(f32x4_mul(v, scale));
        v128_store(out_q.as_mut_ptr().add(i * 4) as *mut v128, q);
    }

    f32x4_extract_lane::<0>(score_vec)
        + f32x4_extract_lane::<1>(score_vec)
        + f32x4_extract_lane::<2>(score_vec)
        + f32x4_extract_lane::<3>(score_vec)
}
