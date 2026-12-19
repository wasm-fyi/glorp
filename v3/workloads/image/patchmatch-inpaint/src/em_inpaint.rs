use crate::nnf::{NearestNeighborField, PATCH_R};
use crate::pyramid::{diffuse_hole_init, downsample_2x_masked, upsample_hole_into, PyramidLevel};
use crate::scene::RgbImage;
use crate::simd_ops::accumulate_patch_vote_relaxed;
use libm::expf;
use rand_chacha::ChaCha8Rng;
use rand_core::SeedableRng;

pub struct InpaintStats {
    pub total_nnf_queries: u64,
    pub mean_final_ssd: f32,
}

fn dilate_mask(mask: &[bool], w: usize, h: usize, radius: usize) -> Vec<bool> {
    let mut out = vec![false; w * h];
    for y in 0..h {
        for x in 0..w {
            let mut hit = false;
            let y0 = y.saturating_sub(radius);
            let y1 = (y + radius).min(h - 1);
            let x0 = x.saturating_sub(radius);
            let x1 = (x + radius).min(w - 1);
            'outer: for yy in y0..=y1 {
                for xx in x0..=x1 {
                    if mask[yy * w + xx] {
                        hit = true;
                        break 'outer;
                    }
                }
            }
            out[y * w + x] = hit;
        }
    }
    out
}

fn em_step_vote(
    img: &mut RgbImage,
    mask: &[bool],
    mask_dilated: &[bool],
    nnf: &NearestNeighborField,
    sigma_sq: f32,
) {
    let w = img.w;
    let h = img.h;
    let mut acc_rgb = vec![0.0f32; w * h * 3];
    let mut acc_w = vec![0.0f32; w * h];

    let inv_2s2 = 1.0 / (2.0 * sigma_sq.max(1e-4));
    for y in PATCH_R..(h - PATCH_R) {
        for x in PATCH_R..(w - PATCH_R) {
            let idx = y * w + x;
            if !mask_dilated[idx] {
                continue;
            }
            let e = nnf.entries[idx];
            let weight = expf(-(e.dist * inv_2s2).min(12.0)) + 1e-3;
            unsafe {
                accumulate_patch_vote_relaxed(
                    &img.data,
                    w,
                    e.sx as usize,
                    e.sy as usize,
                    weight,
                    &mut acc_rgb,
                    &mut acc_w,
                    x,
                    y,
                );
            }
        }
    }

    for y in 0..h {
        for x in 0..w {
            let idx = y * w + x;
            if mask[idx] && acc_w[idx] > 1e-6 {
                let p = idx * 3;
                let inv_w = 1.0 / acc_w[idx];
                img.data[p] = (acc_rgb[p] * inv_w).clamp(0.0, 1.0);
                img.data[p + 1] = (acc_rgb[p + 1] * inv_w).clamp(0.0, 1.0);
                img.data[p + 2] = (acc_rgb[p + 2] * inv_w).clamp(0.0, 1.0);
            }
        }
    }
}

pub fn run_multiscale_em_inpaint(
    masked: &RgbImage,
    mask: &[bool],
) -> (RgbImage, NearestNeighborField, InpaintStats) {
    let lvl0 = PyramidLevel {
        img: masked.clone(),
        mask: mask.to_vec(),
    };
    let lvl1 = downsample_2x_masked(&lvl0.img, &lvl0.mask);
    let mut lvl2 = downsample_2x_masked(&lvl1.img, &lvl1.mask);

    // Coarse initialization via harmonic boundary diffusion
    diffuse_hole_init(&mut lvl2.img, &lvl2.mask, 24);

    let mut levels = [lvl0, lvl1, lvl2];
    let mut rng = ChaCha8Rng::seed_from_u64(0x5041_5443_484D_4154);

    let mut total_queries = 0u64;
    let mut final_nnf = None;

    // Coarse-to-fine EM loop (level 2 -> 1 -> 0)
    for l in (0..3).rev() {
        let em_iters = match l {
            2 => 4,
            1 => 5,
            _ => 5,
        };
        let pm_iters = 4;

        let w = levels[l].img.w;
        let h = levels[l].img.h;
        let mask_dil = dilate_mask(&levels[l].mask, w, h, PATCH_R);
        let mut nnf = NearestNeighborField::new(w, h, &levels[l].mask);
        nnf.init_random(&levels[l].img, &mut rng);

        let hole_pixels = mask_dil.iter().filter(|&&b| b).count() as u64;
        for em in 0..em_iters {
            nnf.run_patchmatch(&levels[l].img, &mask_dil, pm_iters, &mut rng);
            total_queries += hole_pixels * (pm_iters as u64) * 6;
            let sigma_sq = 0.25 * 0.65f32.powi(em as i32);
            em_step_vote(&mut levels[l].img, &levels[l].mask, &mask_dil, &nnf, sigma_sq);
        }

        if l > 0 {
            let (left, right) = levels.split_at_mut(l);
            upsample_hole_into(&right[0].img, &mut left[l - 1].img, &left[l - 1].mask);
        } else {
            final_nnf = Some(nnf);
        }
    }

    let nnf = final_nnf.unwrap();
    let mut ssd_sum = 0.0f32;
    let mut ssd_cnt = 0usize;
    for (idx, &is_hole) in levels[0].mask.iter().enumerate() {
        if is_hole {
            ssd_sum += nnf.entries[idx].dist;
            ssd_cnt += 1;
        }
    }
    let mean_ssd = if ssd_cnt > 0 {
        ssd_sum / ssd_cnt as f32
    } else {
        0.0
    };

    (
        levels[0].img.clone(),
        nnf,
        InpaintStats {
            total_nnf_queries: total_queries,
            mean_final_ssd: mean_ssd,
        },
    )
}
