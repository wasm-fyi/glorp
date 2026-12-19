use crate::scene::RgbImage;

pub struct PyramidLevel {
    pub img: RgbImage,
    pub mask: Vec<bool>,
}

pub fn downsample_2x_masked(img: &RgbImage, mask: &[bool]) -> PyramidLevel {
    let dw = (img.w + 1) / 2;
    let dh = (img.h + 1) / 2;
    let mut out = RgbImage::new(dw, dh);
    let mut out_mask = vec![false; dw * dh];

    for dy in 0..dh {
        for dx in 0..dw {
            let mut sum = [0.0f32; 3];
            let mut known_cnt = 0.0f32;
            let mut all_sum = [0.0f32; 3];
            let mut all_cnt = 0.0f32;

            for ky in 0..2 {
                let sy = (dy * 2 + ky).min(img.h - 1);
                for kx in 0..2 {
                    let sx = (dx * 2 + kx).min(img.w - 1);
                    let p = (sy * img.w + sx) * 3;
                    for c in 0..3 {
                        all_sum[c] += img.data[p + c];
                    }
                    all_cnt += 1.0;
                    if !mask[sy * img.w + sx] {
                        for c in 0..3 {
                            sum[c] += img.data[p + c];
                        }
                        known_cnt += 1.0;
                    }
                }
            }

            let op = (dy * dw + dx) * 3;
            if known_cnt > 0.0 {
                for c in 0..3 {
                    out.data[op + c] = sum[c] / known_cnt;
                }
                out_mask[dy * dw + dx] = false;
            } else {
                for c in 0..3 {
                    out.data[op + c] = all_sum[c] / all_cnt;
                }
                out_mask[dy * dw + dx] = true;
            }
        }
    }

    PyramidLevel {
        img: out,
        mask: out_mask,
    }
}

/// Harmonic boundary diffusion inside the hole so coarsest scale starts smoothly.
pub fn diffuse_hole_init(img: &mut RgbImage, mask: &[bool], iters: usize) {
    let w = img.w;
    let h = img.h;
    let mut tmp = img.data.clone();

    for _ in 0..iters {
        for y in 1..h - 1 {
            for x in 1..w - 1 {
                if !mask[y * w + x] {
                    continue;
                }
                let p = (y * w + x) * 3;
                let pl = (y * w + x - 1) * 3;
                let pr = (y * w + x + 1) * 3;
                let pu = ((y - 1) * w + x) * 3;
                let pd = ((y + 1) * w + x) * 3;
                for c in 0..3 {
                    tmp[p + c] = 0.25
                        * (img.data[pl + c] + img.data[pr + c] + img.data[pu + c] + img.data[pd + c]);
                }
            }
        }
        img.data.copy_from_slice(&tmp);
    }
}

/// Upsamples coarse inpainted hole pixels onto the finer-level hole mask.
pub fn upsample_hole_into(coarse: &RgbImage, fine: &mut RgbImage, fine_mask: &[bool]) {
    let fw = fine.w;
    let fh = fine.h;
    let cw = coarse.w;
    let ch = coarse.h;

    for fy in 0..fh {
        let cyf = (fy as f32 + 0.5) * 0.5 - 0.5;
        let cy0 = (cyf.floor() as isize).clamp(0, ch as isize - 1) as usize;
        let cy1 = (cy0 + 1).min(ch - 1);
        let ty = (cyf - cy0 as f32).clamp(0.0, 1.0);

        for fx in 0..fw {
            if !fine_mask[fy * fw + fx] {
                continue;
            }
            let cxf = (fx as f32 + 0.5) * 0.5 - 0.5;
            let cx0 = (cxf.floor() as isize).clamp(0, cw as isize - 1) as usize;
            let cx1 = (cx0 + 1).min(cw - 1);
            let tx = (cxf - cx0 as f32).clamp(0.0, 1.0);

            let p00 = (cy0 * cw + cx0) * 3;
            let p10 = (cy0 * cw + cx1) * 3;
            let p01 = (cy1 * cw + cx0) * 3;
            let p11 = (cy1 * cw + cx1) * 3;
            let fp = (fy * fw + fx) * 3;

            for c in 0..3 {
                let top = coarse.data[p00 + c] * (1.0 - tx) + coarse.data[p10 + c] * tx;
                let bot = coarse.data[p01 + c] * (1.0 - tx) + coarse.data[p11 + c] * tx;
                fine.data[fp + c] = top * (1.0 - ty) + bot * ty;
            }
        }
    }
}
