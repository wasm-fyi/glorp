use crate::scene::{MattingScene, TrimapLabel};
use crate::simd_ops::poisson_sor_row_relaxed;
use crate::trimap::FgBgEstimate;
use nalgebra::Vector3;

pub fn smooth_vec3_box3(src: &[Vector3<f32>], w: usize, h: usize) -> Vec<Vector3<f32>> {
    let mut dst = vec![Vector3::zeros(); w * h];
    for y in 0..h {
        for x in 0..w {
            let mut sum = Vector3::zeros();
            let mut cnt = 0.0f32;
            let y0 = y.saturating_sub(1);
            let y1 = (y + 1).min(h - 1);
            let x0 = x.saturating_sub(1);
            let x1 = (x + 1).min(w - 1);
            for yy in y0..=y1 {
                for xx in x0..=x1 {
                    sum += src[yy * w + xx];
                    cnt += 1.0;
                }
            }
            dst[y * w + x] = sum / cnt;
        }
    }
    dst
}

pub fn build_unknown_mask(trimap: &[TrimapLabel]) -> Vec<u32> {
    trimap
        .iter()
        .map(|&t| if t == TrimapLabel::Unknown { u32::MAX } else { 0 })
        .collect()
}

pub fn solve_poisson_sor(
    alpha: &mut [f32],
    div_v: &[f32],
    unk_mask: &[u32],
    w: usize,
    h: usize,
    iters: usize,
    omega: f32,
) -> f32 {
    let mut last_diff = 0.0f32;
    for _ in 0..iters {
        let mut diff = 0.0f32;
        for parity in 0..2 {
            for y in 1..h - 1 {
                diff += unsafe {
                    poisson_sor_row_relaxed(alpha, div_v, unk_mask, w, y, parity, omega)
                };
            }
        }
        last_diff = diff;
    }
    last_diff
}

/// Global Poisson Matting (Sun et al., SIGGRAPH 2004):
/// Solves `nabla^2 alpha = div( (grad I . (F - B)) / ||F - B||^2 )`
/// over the unknown trimap band with Dirichlet FG=1 / BG=0 boundary conditions.
pub fn run_global_poisson(
    scene: &MattingScene,
    est: &FgBgEstimate,
    alpha: &mut [f32],
    unk_mask: &[u32],
) -> f32 {
    let w = scene.w;
    let h = scene.h;
    let n = w * h;

    // Smooth F-B field twice to suppress boundary estimation noise
    let mut diff_fb = vec![Vector3::zeros(); n];
    for i in 0..n {
        diff_fb[i] = est.fg[i] - est.bg[i];
    }
    diff_fb = smooth_vec3_box3(&diff_fb, w, h);
    diff_fb = smooth_vec3_box3(&diff_fb, w, h);

    let mut vx = vec![0.0f32; n];
    let mut vy = vec![0.0f32; n];

    for y in 0..h - 1 {
        for x in 0..w - 1 {
            let idx = y * w + x;
            let gx = scene.image[idx + 1] - scene.image[idx];
            let gy = scene.image[idx + w] - scene.image[idx];
            let fb = diff_fb[idx];
            let denom = fb.norm_squared() + 1e-3;
            vx[idx] = gx.dot(&fb) / denom;
            vy[idx] = gy.dot(&fb) / denom;
        }
    }

    let mut div_v = vec![0.0f32; n];
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            let idx = y * w + x;
            div_v[idx] = (vx[idx] - vx[idx - 1]) + (vy[idx] - vy[idx - w]);
        }
    }

    solve_poisson_sor(alpha, &div_v, unk_mask, w, h, 100, 1.55)
}
