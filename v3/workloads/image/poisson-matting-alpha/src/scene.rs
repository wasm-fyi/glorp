use libm::{atan2f, cosf, sinf, sqrtf};
use nalgebra::Vector3;

pub const IMG_W: usize = 128;
pub const IMG_H: usize = 128;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum TrimapLabel {
    Bg,
    Unknown,
    Fg,
}

pub struct MattingScene {
    pub w: usize,
    pub h: usize,
    pub image: Vec<Vector3<f32>>,
    pub alpha_gt: Vec<f32>,
    pub trimap: Vec<TrimapLabel>,
}

pub fn generate_matting_scene() -> MattingScene {
    let w = IMG_W;
    let h = IMG_H;
    let n = w * h;
    let mut image = vec![Vector3::zeros(); n];
    let mut alpha_gt = vec![0.0f32; n];
    let mut trimap = vec![TrimapLabel::Bg; n];

    let cx = w as f32 * 0.5;
    let cy = h as f32 * 0.5;

    for y in 0..h {
        let fy = y as f32 / h as f32;
        for x in 0..w {
            let fx = x as f32 / w as f32;
            let idx = y * w + x;

            // Foreground: warm golden/crimson smoothly textured object
            let fg = Vector3::new(
                0.84 + 0.10 * sinf(fx * 18.0 + fy * 10.0),
                0.38 + 0.12 * cosf(fy * 22.0),
                0.18 + 0.08 * sinf(fx * 14.0),
            );
            // Background: cool teal/slate landscape texture
            let bg = Vector3::new(
                0.12 + 0.08 * cosf(fx * 16.0),
                0.32 + 0.14 * sinf(fy * 14.0 + fx * 6.0),
                0.68 + 0.12 * cosf((fx + fy) * 12.0),
            );

            // Feathered fuzzy boundary (radial star + fine hair strands)
            let dx = x as f32 - cx;
            let dy = y as f32 - cy;
            let r = sqrtf(dx * dx + dy * dy);
            let ang = atan2f(dy, dx);
            let r_edge = 34.0 + 4.5 * sinf(ang * 7.0) + 2.5 * cosf(ang * 19.0);
            let band = 8.0;

            let a = if r <= r_edge - band * 0.5 {
                1.0
            } else if r >= r_edge + band * 0.5 {
                0.0
            } else {
                // Smooth soft transition + fine hair-like modulation
                let t = (r_edge + band * 0.5 - r) / band;
                let hair = 0.14 * sinf(ang * 43.0) * (t * (1.0 - t) * 4.0);
                (t + hair).clamp(0.0, 1.0)
            };

            alpha_gt[idx] = a;
            image[idx] = fg * a + bg * (1.0 - a);

            trimap[idx] = if r <= r_edge - band * 0.75 {
                TrimapLabel::Fg
            } else if r >= r_edge + band * 0.75 {
                TrimapLabel::Bg
            } else {
                TrimapLabel::Unknown
            };
        }
    }

    MattingScene {
        w,
        h,
        image,
        alpha_gt,
        trimap,
    }
}
