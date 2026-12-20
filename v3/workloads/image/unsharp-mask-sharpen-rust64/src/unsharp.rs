use alloc::vec;
use alloc::vec::Vec;

#[derive(Clone, Copy)]
pub struct UnsharpParams {
    /// Sharpening strength in Q8 fixed-point (e.g., 256 = 1.0x, 384 = 1.5x).
    pub amount_q8: i32,
    /// Luma noise threshold in Q4 units (16 = 1.0 luma level).
    pub threshold_q4: i32,
    /// Maximum allowed overshoot outside local 3x3 [min, max] in Q4 units.
    pub halo_margin_q4: i32,
}

pub struct SharpenStats {
    pub out_rgba: Vec<u8>,
    pub suppressed_pixels: u32,
    pub halo_clamped_pixels: u32,
    pub detail_energy: u64,
}

#[inline]
fn clamp_u8(v: i32) -> u8 {
    if v <= 0 {
        0
    } else if v >= 255 {
        255
    } else {
        v as u8
    }
}

pub fn generate_test_image(w: usize, h: usize, seed: u64) -> Vec<u8> {
    let mut rgba = vec![0u8; w * h * 4];
    let mut rng = 0x9e37_79b9_7f4a_7c15u64 ^ seed;

    for y in 0..h {
        for x in 0..w {
            rng = rng.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            let grain = ((rng >> 56) as i32 & 7) - 3;

            let mut r = 48 + ((x * 160) / w) as i32;
            let mut g = 64 + ((y * 140) / h) as i32;
            let mut b = 175 - ((x * 90) / w) as i32;

            // Sharp edge rectangle + diagonal step edge
            if x >= w / 5 && x < (w * 3) / 5 && y >= h / 4 && y < (h * 3) / 4 {
                r = 210;
                g = 110 + (((x + y) & 1) as i32) * 18;
                b = 58;
            }
            if (x as isize - y as isize).abs() <= 4 {
                r = 236;
                g = 236;
                b = 240;
            }

            let idx = (y * w + x) * 4;
            rgba[idx] = clamp_u8(r + grain);
            rgba[idx + 1] = clamp_u8(g + grain);
            rgba[idx + 2] = clamp_u8(b + grain);
            rgba[idx + 3] = 255;
        }
    }
    rgba
}

/// Computes Q4 fixed-point BT.601 luma: (77*R + 150*G + 29*B) >> 4, range [0, 4080].
fn extract_luma_q4(rgba: &[u8], n: usize) -> Vec<i32> {
    let mut luma = Vec::with_capacity(n);
    for i in 0..n {
        let p = i * 4;
        let r = rgba[p] as i32;
        let g = rgba[p + 1] as i32;
        let b = rgba[p + 2] as i32;
        luma.push((77 * r + 150 * g + 29 * b) >> 4);
    }
    luma
}

/// Separable 5x5 binomial Gaussian [1, 4, 6, 4, 1] / 16 per axis with clamped borders.
fn separable_gaussian_5x5(luma: &[i32], w: usize, h: usize) -> Vec<i32> {
    let mut horiz = vec![0i32; w * h];
    let mut blur = vec![0i32; w * h];

    let max_x = (w - 1) as isize;
    for y in 0..h {
        let row = y * w;
        for x in 0..w {
            let ix = x as isize;
            let c_m2 = luma[row + (ix - 2).clamp(0, max_x) as usize];
            let c_m1 = luma[row + (ix - 1).clamp(0, max_x) as usize];
            let c_0 = luma[row + x];
            let c_p1 = luma[row + (ix + 1).clamp(0, max_x) as usize];
            let c_p2 = luma[row + (ix + 2).clamp(0, max_x) as usize];
            horiz[row + x] = c_m2 + 4 * c_m1 + 6 * c_0 + 4 * c_p1 + c_p2;
        }
    }

    let max_y = (h - 1) as isize;
    for y in 0..h {
        let iy = y as isize;
        let r_m2 = ((iy - 2).clamp(0, max_y) as usize) * w;
        let r_m1 = ((iy - 1).clamp(0, max_y) as usize) * w;
        let r_0 = y * w;
        let r_p1 = ((iy + 1).clamp(0, max_y) as usize) * w;
        let r_p2 = ((iy + 2).clamp(0, max_y) as usize) * w;
        for x in 0..w {
            let acc = horiz[r_m2 + x]
                + 4 * horiz[r_m1 + x]
                + 6 * horiz[r_0 + x]
                + 4 * horiz[r_p1 + x]
                + horiz[r_p2 + x];
            blur[r_0 + x] = (acc + 128) >> 8;
        }
    }

    blur
}

pub fn unsharp_mask_sharpen(rgba: &[u8], w: usize, h: usize, params: UnsharpParams) -> SharpenStats {
    let n = w * h;
    let luma = extract_luma_q4(rgba, n);
    let blur = separable_gaussian_5x5(&luma, w, h);

    let mut out = rgba.to_vec();
    let mut suppressed = 0u32;
    let mut halo_clamped = 0u32;
    let mut energy = 0u64;

    let max_x = (w - 1) as isize;
    let max_y = (h - 1) as isize;

    for y in 0..h {
        let iy = y as isize;
        for x in 0..w {
            let ix = x as isize;
            let idx = y * w + x;
            let y_val = luma[idx];
            let diff = y_val - blur[idx];
            let abs_diff = diff.abs();

            if abs_diff <= params.threshold_q4 {
                suppressed += 1;
                continue;
            }

            let detail = if diff > 0 {
                diff - params.threshold_q4
            } else {
                diff + params.threshold_q4
            };

            let raw_delta_q4 = (detail * params.amount_q8) >> 8;

            // Compute 3x3 neighborhood extrema for halo overshoot clamping
            let mut nb_min = y_val;
            let mut nb_max = y_val;
            for dy in -1..=1 {
                let ny = (iy + dy).clamp(0, max_y) as usize;
                for dx in -1..=1 {
                    let nx = (ix + dx).clamp(0, max_x) as usize;
                    let v = luma[ny * w + nx];
                    if v < nb_min {
                        nb_min = v;
                    }
                    if v > nb_max {
                        nb_max = v;
                    }
                }
            }

            let lo = nb_min - params.halo_margin_q4;
            let hi = nb_max + params.halo_margin_q4;
            let candidate = y_val + raw_delta_q4;
            let clamped_y = candidate.clamp(lo, hi);
            if clamped_y != candidate {
                halo_clamped += 1;
            }

            let final_delta_q4 = clamped_y - y_val;
            energy += final_delta_q4.unsigned_abs() as u64;

            let delta_rgb = (final_delta_q4 + if final_delta_q4 >= 0 { 8 } else { -8 }) >> 4;
            let p = idx * 4;
            out[p] = clamp_u8(out[p] as i32 + delta_rgb);
            out[p + 1] = clamp_u8(out[p + 1] as i32 + delta_rgb);
            out[p + 2] = clamp_u8(out[p + 2] as i32 + delta_rgb);
        }
    }

    SharpenStats {
        out_rgba: out,
        suppressed_pixels: suppressed,
        halo_clamped_pixels: halo_clamped,
        detail_energy: energy,
    }
}
