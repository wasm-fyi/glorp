#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;

use crate::gstate::Rgba;
use crate::path::Subpath;

pub const CANVAS_W: usize = 256;
pub const CANVAS_H: usize = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FillRule {
    NonZero,
    EvenOdd,
}

#[derive(Clone, Copy, Debug)]
struct Edge {
    x0: f32,
    y0: f32,
    x1: f32,
    y1: f32,
    dir: i8, // +1 downward, -1 upward
}

pub struct Canvas {
    pub width: usize,
    pub height: usize,
    pub pixels: Vec<u8>, // RGBA8 premultiplied/straight composited onto opaque white page
    cov_row: Vec<u8>,
    sub_cov: Vec<u8>,
}

impl Canvas {
    pub fn new(width: usize, height: usize) -> Self {
        let mut pixels = vec![255u8; width * height * 4];
        // Initialize opaque white PDF page background
        for px in pixels.chunks_exact_mut(4) {
            px[0] = 255;
            px[1] = 255;
            px[2] = 255;
            px[3] = 255;
        }
        Self {
            width,
            height,
            pixels,
            cov_row: vec![0u8; width],
            sub_cov: vec![0u8; width],
        }
    }

    fn build_edges(subs: &[Subpath]) -> (Vec<Edge>, f32, f32) {
        let mut edges = Vec::new();
        let mut min_y = f32::INFINITY;
        let mut max_y = f32::NEG_INFINITY;

        for s in subs {
            if s.pts.len() < 2 {
                continue;
            }
            let n = s.pts.len();
            for i in 0..n {
                let p0 = s.pts[i];
                let p1 = if i + 1 < n { s.pts[i + 1] } else { s.pts[0] };
                if (p0.y - p1.y).abs() < 1e-5 {
                    continue;
                }
                let (top, bot, dir) = if p0.y < p1.y {
                    (p0, p1, 1i8)
                } else {
                    (p1, p0, -1i8)
                };
                if top.y < min_y {
                    min_y = top.y;
                }
                if bot.y > max_y {
                    max_y = bot.y;
                }
                edges.push(Edge {
                    x0: top.x,
                    y0: top.y,
                    x1: bot.x,
                    y1: bot.y,
                    dir,
                });
            }
        }
        (edges, min_y, max_y)
    }

    #[inline]
    fn scanline_cover_4x(
        edges: &[Edge],
        y_px: usize,
        width: usize,
        rule: FillRule,
        out_cov: &mut [u8],
        hits: &mut Vec<(f32, i8)>,
    ) {
        out_cov.fill(0);
        // 4 sub-scanlines per pixel row
        const SUBS: [f32; 4] = [0.125, 0.375, 0.625, 0.875];
        for &sub_off in &SUBS {
            let sy = (y_px as f32) + sub_off;
            hits.clear();
            for e in edges {
                if e.y0 <= sy && sy < e.y1 {
                    let t = (sy - e.y0) / (e.y1 - e.y0);
                    let x = e.x0 + (e.x1 - e.x0) * t;
                    hits.push((x, e.dir));
                }
            }
            if hits.is_empty() {
                continue;
            }
            hits.sort_unstable_by(|a, b| a.0.total_cmp(&b.0));

            let mut winding: i32 = 0;
            let mut i = 0;
            while i < hits.len() {
                let x_start = hits[i].0;
                winding += hits[i].1 as i32;
                i += 1;
                while i < hits.len() && (hits[i].0 - x_start).abs() < 1e-4 {
                    winding += hits[i].1 as i32;
                    i += 1;
                }
                let inside = match rule {
                    FillRule::NonZero => winding != 0,
                    FillRule::EvenOdd => (winding & 1) != 0,
                };
                if inside && i < hits.len() {
                    let x_end = hits[i].0;
                    let c0 = (x_start.floor() as isize).max(0) as usize;
                    let c1 = (x_end.ceil() as isize).min(width as isize).max(0) as usize;
                    for px in c0..c1 {
                        let px_l = px as f32;
                        let px_r = px_l + 1.0;
                        let ov = (x_end.min(px_r) - x_start.max(px_l)).max(0.0);
                        let add = (ov * 63.75 + 0.5) as u16; // 255 / 4 = 63.75
                        out_cov[px] = (out_cov[px] as u16 + add).min(255) as u8;
                    }
                }
            }
        }
    }

    pub fn fill_subpaths(
        &mut self,
        subs: &[Subpath],
        color: Rgba,
        rule: FillRule,
        clip_mask: &[u8],
    ) {
        if color.a == 0 {
            return;
        }
        let (edges, min_y, max_y) = Self::build_edges(subs);
        if edges.is_empty() {
            return;
        }
        let y_start = (min_y.floor() as isize).max(0) as usize;
        let y_end = (max_y.ceil() as isize).min(self.height as isize).max(0) as usize;
        if y_start >= y_end {
            return;
        }

        let mut hits = Vec::with_capacity(64);
        for y in y_start..y_end {
            Self::scanline_cover_4x(&edges, y, self.width, rule, &mut self.cov_row, &mut hits);
            let row_off = y * self.width;
            for x in 0..self.width {
                let c = self.cov_row[x];
                if c != 0 {
                    let clip = clip_mask[row_off + x];
                    let combined = ((c as u32 * clip as u32 * color.a as u32) + 32512) / 65025;
                    self.sub_cov[x] = combined as u8;
                } else {
                    self.sub_cov[x] = 0;
                }
            }
            blend_span_simd(
                &mut self.pixels[row_off * 4..(row_off + self.width) * 4],
                &self.sub_cov[..self.width],
                color,
            );
        }
    }

    pub fn intersect_clip(&mut self, subs: &[Subpath], rule: FillRule, clip_mask: &mut [u8]) {
        let (edges, min_y, max_y) = Self::build_edges(subs);
        let y_start = (min_y.floor() as isize).max(0) as usize;
        let y_end = (max_y.ceil() as isize).min(self.height as isize).max(0) as usize;

        for y in 0..y_start.min(self.height) {
            let row = &mut clip_mask[y * self.width..(y + 1) * self.width];
            row.fill(0);
        }
        let mut hits = Vec::with_capacity(64);
        for y in y_start..y_end {
            Self::scanline_cover_4x(&edges, y, self.width, rule, &mut self.cov_row, &mut hits);
            let row = &mut clip_mask[y * self.width..(y + 1) * self.width];
            for x in 0..self.width {
                row[x] = ((row[x] as u16 * self.cov_row[x] as u16 + 127) / 255) as u8;
            }
        }
        for y in y_end.min(self.height)..self.height {
            let row = &mut clip_mask[y * self.width..(y + 1) * self.width];
            row.fill(0);
        }
    }
}

fn blend_span_simd(dst_rgba: &mut [u8], eff_alpha: &[u8], src: Rgba) {
    let n = eff_alpha.len();
    let mut x = 0usize;

    #[cfg(target_arch = "wasm32")]
    {
        let src_r = i16x8_splat(src.r as i16);
        let src_g = i16x8_splat(src.g as i16);
        let src_b = i16x8_splat(src.b as i16);
        let c255 = i16x8_splat(255);
        let c128 = i16x8_splat(128);

        while x + 4 <= n {
            let a0 = eff_alpha[x] as u32;
            let a1 = eff_alpha[x + 1] as u32;
            let a2 = eff_alpha[x + 2] as u32;
            let a3 = eff_alpha[x + 3] as u32;
            if (a0 | a1 | a2 | a3) == 0 {
                x += 4;
                continue;
            }

            let dst_ptr = unsafe { dst_rgba.as_mut_ptr().add(x * 4) };
            let dv = unsafe { v128_load(dst_ptr as *const v128) };
            // Extract 4 pixels' R, G, B into low 4 lanes of i16x8
            let d_lo = u16x8_extend_low_u8x16(dv); // [r0,g0,b0,a0, r1,g1,b1,a1]
            let d_hi = u16x8_extend_high_u8x16(dv); // [r2,g2,b2,a2, r3,g3,b3,a3]

            let dr = i16x8_shuffle::<0, 4, 8, 12, 0, 0, 0, 0>(d_lo, d_hi);
            let dg = i16x8_shuffle::<1, 5, 9, 13, 0, 0, 0, 0>(d_lo, d_hi);
            let db = i16x8_shuffle::<2, 6, 10, 14, 0, 0, 0, 0>(d_lo, d_hi);

            let av = i16x8(a0 as i16, a1 as i16, a2 as i16, a3 as i16, 0, 0, 0, 0);
            let inv_a = i16x8_sub(c255, av);

            // out = (src * a + dst * (255 - a) + 128) / 255  (fast /255 approx: (t + (t >> 8) + 1) >> 8)
            let rr = i16x8_add(i16x8_mul(src_r, av), i16x8_mul(dr, inv_a));
            let gg = i16x8_add(i16x8_mul(src_g, av), i16x8_mul(dg, inv_a));
            let bb = i16x8_add(i16x8_mul(src_b, av), i16x8_mul(db, inv_a));

            let rr = u16x8_shr(i16x8_add(i16x8_add(rr, c128), u16x8_shr(rr, 8)), 8);
            let gg = u16x8_shr(i16x8_add(i16x8_add(gg, c128), u16x8_shr(gg, 8)), 8);
            let bb = u16x8_shr(i16x8_add(i16x8_add(bb, c128), u16x8_shr(bb, 8)), 8);

            // Interleave back to RGBA8
            let rg = i16x8_shuffle::<0, 8, 1, 9, 2, 10, 3, 11>(rr, gg);
            let ba = i16x8_shuffle::<0, 8, 1, 9, 2, 10, 3, 11>(bb, c255);
            let px01 = i16x8_shuffle::<0, 1, 8, 9, 2, 3, 10, 11>(rg, ba);
            let px23 = i16x8_shuffle::<4, 5, 12, 13, 6, 7, 14, 15>(rg, ba);
            let packed = u8x16_narrow_i16x8(px01, px23);
            unsafe { v128_store(dst_ptr as *mut v128, packed) };

            x += 4;
        }
    }

    while x < n {
        let a = eff_alpha[x] as u16;
        if a != 0 {
            let inv = 255 - a;
            let p = &mut dst_rgba[x * 4..x * 4 + 4];
            p[0] = ((src.r as u16 * a + p[0] as u16 * inv + 127) / 255) as u8;
            p[1] = ((src.g as u16 * a + p[1] as u16 * inv + 127) / 255) as u8;
            p[2] = ((src.b as u16 * a + p[2] as u16 * inv + 127) / 255) as u8;
            p[3] = 255;
        }
        x += 1;
    }
}
