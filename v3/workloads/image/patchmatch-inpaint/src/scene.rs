use libm::{cosf, sinf};

pub const IMG_W: usize = 72;
pub const IMG_H: usize = 72;

#[derive(Clone)]
pub struct RgbImage {
    pub w: usize,
    pub h: usize,
    /// Planar RGB stored as interleaved RGB per pixel `[R0, G0, B0, R1, ...]` in `[0.0, 1.0]`
    pub data: Vec<f32>,
}

impl RgbImage {
    pub fn new(w: usize, h: usize) -> Self {
        Self {
            w,
            h,
            data: vec![0.0; w * h * 3],
        }
    }

    #[inline(always)]
    pub fn idx(&self, x: usize, y: usize) -> usize {
        (y * self.w + x) * 3
    }
}

pub struct InpaintScene {
    pub ground_truth: RgbImage,
    pub masked: RgbImage,
    /// `true` = hole pixel to reconstruct, `false` = known pixel
    pub mask: Vec<bool>,
}

pub fn generate_scene() -> InpaintScene {
    let mut gt = RgbImage::new(IMG_W, IMG_H);
    let mut masked = RgbImage::new(IMG_W, IMG_H);
    let mut mask = vec![false; IMG_W * IMG_H];

    for y in 0..IMG_H {
        let fy = y as f32 / IMG_H as f32;
        for x in 0..IMG_W {
            let fx = x as f32 / IMG_W as f32;

            // Repeating textured architectural tile + diagonal wave pattern
            // so PatchMatch has rich true self-similar patches across the frame!
            let tx = (x % 12) as f32 / 12.0;
            let ty = (y % 12) as f32 / 12.0;
            let mortar = if (x % 12 == 0) || (y % 12 == 0) { 0.18 } else { 1.0 };
            let wave = 0.5 + 0.5 * sinf(fx * 12.566 + fy * 6.283);
            let grain = 0.08 * cosf(tx * 18.85 + ty * 12.56);

            let r = (0.30 + 0.45 * wave + grain) * mortar;
            let g = (0.25 + 0.35 * (1.0 - wave) + 0.20 * fy + grain) * mortar;
            let b = (0.48 + 0.28 * sinf(fx * 9.42) - grain) * mortar;

            let idx = gt.idx(x, y);
            gt.data[idx] = r.clamp(0.0, 1.0);
            gt.data[idx + 1] = g.clamp(0.0, 1.0);
            gt.data[idx + 2] = b.clamp(0.0, 1.0);

            // Mask out a central 14x14 hole + a narrow diagonal scratch
            let in_box = (x >= 29 && x < 43) && (y >= 29 && y < 43);
            let on_scratch = (x >= 12 && x <= 26) && ((x as i32 - y as i32).abs() <= 1);
            let is_hole = in_box || on_scratch;
            mask[y * IMG_W + x] = is_hole;

            if is_hole {
                // Corrupt hole with neutral grey prior to diffusion init
                masked.data[idx] = 0.5;
                masked.data[idx + 1] = 0.5;
                masked.data[idx + 2] = 0.5;
            } else {
                masked.data[idx] = gt.data[idx];
                masked.data[idx + 1] = gt.data[idx + 1];
                masked.data[idx + 2] = gt.data[idx + 2];
            }
        }
    }

    InpaintScene {
        ground_truth: gt,
        masked,
        mask,
    }
}
