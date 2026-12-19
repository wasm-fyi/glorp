use crate::global_poisson::{smooth_vec3_box3, solve_poisson_sor};
use crate::scene::{MattingScene, TrimapLabel};
use crate::trimap::FgBgEstimate;
use nalgebra::Vector3;

/// Local Poisson Matting refinement:
/// 1. Updates F and B locally in the unknown band using confident neighbors
///    (alpha > 0.90 for FG, alpha < 0.10 for BG) inside a 9x9 window.
/// 2. Computes full local matte gradient:
///    v = ((grad I - alpha grad F - (1-alpha) grad B) . (F - B)) / ||F - B||^2
/// 3. Solves refined local Poisson equation via Red-Black SOR.
pub fn run_local_poisson_refinement(
    scene: &MattingScene,
    est: &FgBgEstimate,
    alpha: &mut [f32],
    unk_mask: &[u32],
) -> f32 {
    let w = scene.w;
    let h = scene.h;
    let n = w * h;

    let mut local_fg = est.fg.clone();
    let mut local_bg = est.bg.clone();

    let radius = 4isize;
    for y in 0..h {
        for x in 0..w {
            let idx = y * w + x;
            if scene.trimap[idx] != TrimapLabel::Unknown {
                continue;
            }
            let mut sum_f = Vector3::zeros();
            let mut wf = 0.0f32;
            let mut sum_b = Vector3::zeros();
            let mut wb = 0.0f32;

            for dy in -radius..=radius {
                let yy = y as isize + dy;
                if yy < 0 || yy >= h as isize {
                    continue;
                }
                for dx in -radius..=radius {
                    let xx = x as isize + dx;
                    if xx < 0 || xx >= w as isize {
                        continue;
                    }
                    let nidx = yy as usize * w + xx as usize;
                    let a = alpha[nidx];
                    let dist2 = (dx * dx + dy * dy) as f32 + 1.0;
                    if a >= 0.88 {
                        let wt = a / dist2;
                        sum_f += scene.image[nidx] * wt;
                        wf += wt;
                    }
                    if a <= 0.12 {
                        let wt = (1.0 - a) / dist2;
                        sum_b += scene.image[nidx] * wt;
                        wb += wt;
                    }
                }
            }

            if wf > 0.05 {
                local_fg[idx] = sum_f / wf;
            }
            if wb > 0.05 {
                local_bg[idx] = sum_b / wb;
            }
        }
    }

    let mut diff_fb = vec![Vector3::zeros(); n];
    for i in 0..n {
        diff_fb[i] = local_fg[i] - local_bg[i];
    }
    diff_fb = smooth_vec3_box3(&diff_fb, w, h);

    let mut vx = vec![0.0f32; n];
    let mut vy = vec![0.0f32; n];

    for y in 0..h - 1 {
        for x in 0..w - 1 {
            let idx = y * w + x;
            let a = alpha[idx];
            let gi_x = scene.image[idx + 1] - scene.image[idx];
            let gi_y = scene.image[idx + w] - scene.image[idx];
            let gf_x = local_fg[idx + 1] - local_fg[idx];
            let gf_y = local_fg[idx + w] - local_fg[idx];
            let gb_x = local_bg[idx + 1] - local_bg[idx];
            let gb_y = local_bg[idx + w] - local_bg[idx];

            let num_x = gi_x - gf_x * a - gb_x * (1.0 - a);
            let num_y = gi_y - gf_y * a - gb_y * (1.0 - a);
            let fb = diff_fb[idx];
            let denom = fb.norm_squared() + 1e-3;
            vx[idx] = num_x.dot(&fb) / denom;
            vy[idx] = num_y.dot(&fb) / denom;
        }
    }

    let mut div_v = vec![0.0f32; n];
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            let idx = y * w + x;
            div_v[idx] = (vx[idx] - vx[idx - 1]) + (vy[idx] - vy[idx - w]);
        }
    }

    solve_poisson_sor(alpha, &div_v, unk_mask, w, h, 80, 1.50)
}
