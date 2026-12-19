use alloc::vec;
use alloc::vec::Vec;
use core::arch::wasm32::*;
use kurbo::{BezPath, PathEl, Point};

pub const WIDTH: usize = 256;
pub const HEIGHT: usize = 256;
pub const BAND_H: usize = 16;
pub const CELL_STRIDE: usize = WIDTH + 4; // 260 (4-aligned sentinel tail)

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum FillRule {
    NonZero,
    EvenOdd,
}

#[derive(Clone, Copy)]
pub struct EdgeSeg {
    pub x0: i32, // 24.8 fixed point
    pub y0: i32,
    pub x1: i32,
    pub y1: i32,
}

pub struct AnalyticRasterizer {
    pub fb: Vec<u32>, // RGBA8 packed as 0xAABBGGRR
    cover: Vec<i32>,
    area: Vec<i32>,
    row_dirty: [bool; BAND_H],
    edges: Vec<EdgeSeg>,
}

impl AnalyticRasterizer {
    pub fn new() -> Self {
        Self {
            fb: vec![0xFF10_141Cu32; WIDTH * HEIGHT],
            cover: vec![0i32; BAND_H * CELL_STRIDE],
            area: vec![0i32; BAND_H * CELL_STRIDE],
            row_dirty: [false; BAND_H],
            edges: Vec::with_capacity(2048),
        }
    }

    pub fn clear(&mut self, rgba: u32) {
        self.fb.fill(rgba);
    }

    #[inline]
    fn to_fp(v: f64) -> i32 {
        libm::round(v * 256.0) as i32
    }

    pub fn build_edges_from_path(&mut self, path: &BezPath, tolerance: f64) {
        self.edges.clear();
        let mut start = Point::ZERO;
        let mut cur = Point::ZERO;
        let mut has_cur = false;

        kurbo::flatten(path.elements().iter().copied(), tolerance, |el| match el {
            PathEl::MoveTo(p) => {
                if has_cur && (cur.y - start.y).abs() > 1e-6 {
                    self.push_seg(cur, start);
                }
                start = p;
                cur = p;
                has_cur = true;
            }
            PathEl::LineTo(p) => {
                self.push_seg(cur, p);
                cur = p;
            }
            PathEl::ClosePath => {
                if has_cur {
                    self.push_seg(cur, start);
                    cur = start;
                }
            }
            _ => {}
        });
        if has_cur && (cur.y - start.y).abs() > 1e-6 {
            self.push_seg(cur, start);
        }
    }

    #[inline]
    fn push_seg(&mut self, a: Point, b: Point) {
        let x0 = Self::to_fp(a.x);
        let y0 = Self::to_fp(a.y);
        let x1 = Self::to_fp(b.x);
        let y1 = Self::to_fp(b.y);
        if y0 == y1 {
            return;
        }
        let min_y = y0.min(y1);
        let max_y = y0.max(y1);
        if max_y <= 0 || min_y >= (HEIGHT as i32) * 256 {
            return;
        }
        self.edges.push(EdgeSeg { x0, y0, x1, y1 });
    }

    pub fn rasterize_path(&mut self, path: &BezPath, rgba: u32, fill_rule: FillRule) {
        self.build_edges_from_path(path, 0.25);
        if self.edges.is_empty() {
            return;
        }

        let num_bands = HEIGHT / BAND_H;
        for band in 0..num_bands {
            let band_y0 = (band * BAND_H) as i32;
            let band_y1 = band_y0 + BAND_H as i32;
            let y0_fp = band_y0 << 8;
            let y1_fp = band_y1 << 8;

            self.row_dirty = [false; BAND_H];
            self.cover.fill(0);
            self.area.fill(0);

            let mut any_in_band = false;
            for i in 0..self.edges.len() {
                let e = self.edges[i];
                let ey_min = e.y0.min(e.y1);
                let ey_max = e.y0.max(e.y1);
                if ey_max <= y0_fp || ey_min >= y1_fp {
                    continue;
                }
                any_in_band = true;
                self.accumulate_edge_in_band(e, band_y0, y0_fp, y1_fp);
            }

            if !any_in_band {
                continue;
            }

            self.composite_band_simd(band_y0 as usize, rgba, fill_rule);
        }
    }

    fn accumulate_edge_in_band(&mut self, e: EdgeSeg, band_y0: i32, y0_fp: i32, y1_fp: i32) {
        let (mut ax, mut ay, mut bx, mut by, dir) = if e.y0 < e.y1 {
            (e.x0, e.y0, e.x1, e.y1, 1i32)
        } else {
            (e.x1, e.y1, e.x0, e.y0, -1i32)
        };

        let total_dx = (bx - ax) as i64;
        let total_dy = (by - ay) as i64;

        // Clip segment vertically to the current band [y0_fp, y1_fp]
        if ay < y0_fp {
            ax = ax + ((total_dx * (y0_fp - ay) as i64) / total_dy) as i32;
            ay = y0_fp;
        }
        if by > y1_fp {
            let orig_ax = if e.y0 < e.y1 { e.x0 } else { e.x1 };
            let orig_ay = if e.y0 < e.y1 { e.y0 } else { e.y1 };
            bx = orig_ax + ((total_dx * (y1_fp - orig_ay) as i64) / total_dy) as i32;
            by = y1_fp;
        }
        if ay >= by {
            return;
        }

        let start_row = ay >> 8;
        let end_row = (by - 1) >> 8;

        let mut cur_y = ay;
        let mut cur_x = ax;
        let seg_dx = (bx - ax) as i64;
        let seg_dy = (by - ay) as i64;

        for row in start_row..=end_row {
            let next_row_y = ((row + 1) << 8).min(by);
            let next_x = if next_row_y == by {
                bx
            } else {
                ax + ((seg_dx * (next_row_y - ay) as i64) / seg_dy) as i32
            };

            let dy = (next_row_y - cur_y) * dir;
            if dy != 0 {
                let local_row = (row - band_y0) as usize;
                self.row_dirty[local_row] = true;
                self.accumulate_row_span(local_row, cur_x, next_x, dy);
            }

            cur_y = next_row_y;
            cur_x = next_x;
        }
    }

    #[inline]
    fn accumulate_row_span(&mut self, local_row: usize, x0: i32, x1: i32, dy: i32) {
        let base = local_row * CELL_STRIDE;
        let max_x = (WIDTH as i32) << 8;

        let sx0 = x0.min(x1).clamp(0, max_x);
        let sx1 = x0.max(x1).clamp(0, max_x);

        let ix0 = (sx0 >> 8) as usize;
        let ix1 = (sx1 >> 8) as usize;
        let fx0 = sx0 & 255;
        let fx1 = sx1 & 255;

        if ix0 == ix1 {
            self.cover[base + ix0] += dy;
            self.area[base + ix0] += dy * (fx0 + fx1);
            return;
        }

        let dx = (sx1 - sx0) as i64;
        // First partial cell ix0: [fx0, 256]
        let bx0 = ((ix0 as i32 + 1) << 8) - sx0;
        let mut y_prev = ((dy as i64 * bx0 as i64) / dx) as i32;
        self.cover[base + ix0] += y_prev;
        self.area[base + ix0] += y_prev * (fx0 + 256);

        // Full cells between ix0+1 .. ix1
        for ix in (ix0 + 1)..ix1 {
            let bx = ((ix as i32 + 1) << 8) - sx0;
            let y_next = ((dy as i64 * bx as i64) / dx) as i32;
            let dy_c = y_next - y_prev;
            self.cover[base + ix] += dy_c;
            self.area[base + ix] += dy_c * 256;
            y_prev = y_next;
        }

        // Last cell ix1: [0, fx1]
        let dy_last = dy - y_prev;
        self.cover[base + ix1] += dy_last;
        self.area[base + ix1] += dy_last * fx1;
    }

    /// SIMD128 4-pixel-wide prefix sum + coverage computation + Porter-Duff SrcOver compositing.
    fn composite_band_simd(&mut self, band_y0: usize, rgba: u32, fill_rule: FillRule) {
        let src_r = (rgba & 0xFF) as i32;
        let src_g = ((rgba >> 8) & 0xFF) as i32;
        let src_b = ((rgba >> 16) & 0xFF) as i32;
        let src_a = ((rgba >> 24) & 0xFF) as i32;

        let sr_vec = i32x4_splat(src_r);
        let sg_vec = i32x4_splat(src_g);
        let sb_vec = i32x4_splat(src_b);
        let sa_vec = i32x4_splat(src_a);
        let mask_ff = i32x4_splat(0xFF);
        let c255 = i32x4_splat(255);
        let c511 = i32x4_splat(511);
        let zero = i32x4_splat(0);

        for local_row in 0..BAND_H {
            if !self.row_dirty[local_row] {
                continue;
            }
            let row_base = local_row * CELL_STRIDE;
            let fb_row = (band_y0 + local_row) * WIDTH;
            let mut running_cover = 0i32;

            let mut x = 0usize;
            while x < WIDTH {
                unsafe {
                    let cov_ptr = self.cover.as_ptr().add(row_base + x) as *const v128;
                    let area_ptr = self.area.as_ptr().add(row_base + x) as *const v128;
                    let c_vec = v128_load(cov_ptr);
                    let a_vec = v128_load(area_ptr);

                    // 4-lane inclusive prefix scan in SIMD128:
                    // step 1: shift left by 1 lane with zero fill -> [0, c0, c1, c2]
                    let s1 = i32x4_shuffle::<4, 0, 1, 2>(c_vec, zero);
                    let p1 = i32x4_add(c_vec, s1);
                    // step 2: shift left by 2 lanes with zero fill -> [0, 0, p1[0], p1[1]]
                    let s2 = i32x4_shuffle::<4, 5, 0, 1>(p1, zero);
                    let p2 = i32x4_add(p1, s2);

                    let carry = i32x4_splat(running_cover);
                    let total_cov = i32x4_add(p2, carry);
                    running_cover = i32x4_extract_lane::<3>(total_cov);

                    // Exact coverage = (total_cov << 9) - area
                    let cov_fp = i32x4_sub(i32x4_shl(total_cov, 9), a_vec);
                    let abs_cov = i32x4_shr(i32x4_abs(cov_fp), 9);

                    let alpha = match fill_rule {
                        FillRule::NonZero => i32x4_min(abs_cov, c255),
                        FillRule::EvenOdd => {
                            let m = v128_and(abs_cov, c511);
                            let over = i32x4_gt(m, c255);
                            v128_bitselect(i32x4_sub(c511, m), m, over)
                        }
                    };

                    // Skip SIMD blending if all 4 pixels have zero coverage
                    if i32x4_all_true(i32x4_eq(alpha, zero)) {
                        x += 4;
                        continue;
                    }

                    // Effective alpha = (alpha * src_a + 127) / 255 ≈ ((alpha * src_a + 128) * 257) >> 16
                    let eff_a = i32x4_shr(
                        i32x4_mul(
                            i32x4_add(i32x4_mul(alpha, sa_vec), i32x4_splat(128)),
                            i32x4_splat(257),
                        ),
                        16,
                    );
                    let inv_a = i32x4_sub(c255, eff_a);

                    let dst_ptr = self.fb.as_mut_ptr().add(fb_row + x) as *mut v128;
                    let dst = v128_load(dst_ptr);

                    let dr = v128_and(dst, mask_ff);
                    let dg = v128_and(u32x4_shr(dst, 8), mask_ff);
                    let db = v128_and(u32x4_shr(dst, 16), mask_ff);

                    let or = i32x4_shr(
                        i32x4_mul(
                            i32x4_add(i32x4_add(i32x4_mul(sr_vec, eff_a), i32x4_mul(dr, inv_a)), i32x4_splat(128)),
                            i32x4_splat(257),
                        ),
                        16,
                    );
                    let og = i32x4_shr(
                        i32x4_mul(
                            i32x4_add(i32x4_add(i32x4_mul(sg_vec, eff_a), i32x4_mul(dg, inv_a)), i32x4_splat(128)),
                            i32x4_splat(257),
                        ),
                        16,
                    );
                    let ob = i32x4_shr(
                        i32x4_mul(
                            i32x4_add(i32x4_add(i32x4_mul(sb_vec, eff_a), i32x4_mul(db, inv_a)), i32x4_splat(128)),
                            i32x4_splat(257),
                        ),
                        16,
                    );

                    let out = v128_or(
                        v128_or(or, i32x4_shl(og, 8)),
                        v128_or(i32x4_shl(ob, 16), i32x4_splat(0xFF00_0000u32 as i32)),
                    );
                    v128_store(dst_ptr, out);
                }
                x += 4;
            }
        }
    }
}
