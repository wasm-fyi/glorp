use crate::scene::{MattingScene, TrimapLabel};
use nalgebra::Vector3;

pub struct FgBgEstimate {
    pub fg: Vec<Vector3<f32>>,
    pub bg: Vec<Vector3<f32>>,
    pub dist_fg: Vec<f32>,
    pub dist_bg: Vec<f32>,
}

/// Two-pass 3x3 Chamfer geodesic distance transform propagating nearest known
/// foreground and background RGB samples across the unknown trimap band.
pub fn propagate_fg_bg_chamfer(scene: &MattingScene) -> FgBgEstimate {
    let w = scene.w;
    let h = scene.h;
    let n = w * h;
    let inf = 1e6f32;

    let mut fg = scene.image.clone();
    let mut bg = scene.image.clone();
    let mut dist_fg = vec![inf; n];
    let mut dist_bg = vec![inf; n];

    for i in 0..n {
        match scene.trimap[i] {
            TrimapLabel::Fg => dist_fg[i] = 0.0,
            TrimapLabel::Bg => dist_bg[i] = 0.0,
            TrimapLabel::Unknown => {}
        }
    }

    let fwd_offsets: [(isize, isize, f32); 4] = [(-1, 0, 1.0), (0, -1, 1.0), (-1, -1, 1.414), (1, -1, 1.414)];
    let bwd_offsets: [(isize, isize, f32); 4] = [(1, 0, 1.0), (0, 1, 1.0), (1, 1, 1.414), (-1, 1, 1.414)];

    for _pass in 0..2 {
        // Forward scan
        for y in 0..h {
            for x in 0..w {
                let idx = y * w + x;
                for &(dx, dy, step) in &fwd_offsets {
                    let nx = x as isize + dx;
                    let ny = y as isize + dy;
                    if nx >= 0 && nx < w as isize && ny >= 0 && ny < h as isize {
                        let nidx = ny as usize * w + nx as usize;
                        if dist_fg[nidx] + step < dist_fg[idx] {
                            dist_fg[idx] = dist_fg[nidx] + step;
                            fg[idx] = fg[nidx];
                        }
                        if dist_bg[nidx] + step < dist_bg[idx] {
                            dist_bg[idx] = dist_bg[nidx] + step;
                            bg[idx] = bg[nidx];
                        }
                    }
                }
            }
        }
        // Backward scan
        for y in (0..h).rev() {
            for x in (0..w).rev() {
                let idx = y * w + x;
                for &(dx, dy, step) in &bwd_offsets {
                    let nx = x as isize + dx;
                    let ny = y as isize + dy;
                    if nx >= 0 && nx < w as isize && ny >= 0 && ny < h as isize {
                        let nidx = ny as usize * w + nx as usize;
                        if dist_fg[nidx] + step < dist_fg[idx] {
                            dist_fg[idx] = dist_fg[nidx] + step;
                            fg[idx] = fg[nidx];
                        }
                        if dist_bg[nidx] + step < dist_bg[idx] {
                            dist_bg[idx] = dist_bg[nidx] + step;
                            bg[idx] = bg[nidx];
                        }
                    }
                }
            }
        }
    }

    FgBgEstimate {
        fg,
        bg,
        dist_fg,
        dist_bg,
    }
}

/// Computes an initial distance-weighted alpha estimate from the Chamfer distances.
pub fn initial_alpha_from_trimap(scene: &MattingScene, est: &FgBgEstimate) -> Vec<f32> {
    let n = scene.w * scene.h;
    let mut alpha = vec![0.0f32; n];
    for i in 0..n {
        alpha[i] = match scene.trimap[i] {
            TrimapLabel::Fg => 1.0,
            TrimapLabel::Bg => 0.0,
            TrimapLabel::Unknown => {
                let df = est.dist_fg[i];
                let db = est.dist_bg[i];
                (db / (df + db + 1e-6)).clamp(0.0, 1.0)
            }
        };
    }
    alpha
}
