use crate::geom_decode::{DecodedPolygon, DecodedScene, RoadClass};
use crate::label_place::LabelBox;
use core::arch::wasm32::*;
use glam::Vec2;

pub const TILE_PX: usize = 512;

#[inline]
fn blend_span_relaxed(dst: &mut [u8], x0: usize, x1: usize, r: u8, g: u8, b: u8, a: u8) {
    let alpha = a as f32 / 255.0;
    let inv_a = 1.0 - alpha;
    let sr = r as f32 * alpha;
    let sg = g as f32 * alpha;
    let sb = b as f32 * alpha;

    let mut x = x0;
    let v_inv = f32x4_splat(inv_a);
    let v_src = f32x4(sr, sg, sb, 255.0);
    let v_half = f32x4_splat(0.5);
    let v_zero = f32x4_splat(0.0);
    let v_255 = f32x4_splat(255.0);

    while x < x1 {
        let off = x * 4;
        let dr = dst[off] as f32;
        let dg = dst[off + 1] as f32;
        let db = dst[off + 2] as f32;
        let v_dst = f32x4(dr, dg, db, 0.0);
        let blended = f32x4_relaxed_madd(v_dst, v_inv, v_src);
        let clamped = f32x4_relaxed_min(f32x4_relaxed_max(blended, v_zero), v_255);
        let qi = i32x4_relaxed_trunc_f32x4(f32x4_add(clamped, v_half));
        dst[off] = i32x4_extract_lane::<0>(qi) as u8;
        dst[off + 1] = i32x4_extract_lane::<1>(qi) as u8;
        dst[off + 2] = i32x4_extract_lane::<2>(qi) as u8;
        dst[off + 3] = 255;
        x += 1;
    }
}

fn fill_polygon_even_odd(fb: &mut [u8], poly: &DecodedPolygon, color: [u8; 4]) {
    let mut min_y = TILE_PX as f32;
    let mut max_y = 0.0f32;
    for p in &poly.outer {
        if p.y < min_y {
            min_y = p.y;
        }
        if p.y > max_y {
            max_y = p.y;
        }
    }
    let y0 = (min_y.floor() as isize).clamp(0, TILE_PX as isize - 1) as usize;
    let y1 = (max_y.ceil() as isize).clamp(0, TILE_PX as isize - 1) as usize;

    let mut xs: Vec<f32> = Vec::with_capacity(16);
    for y in y0..=y1 {
        let sy = y as f32 + 0.5;
        xs.clear();

        let scan_ring = |ring: &[Vec2], out: &mut Vec<f32>| {
            let n = ring.len();
            for i in 0..n {
                let a = ring[i];
                let b = ring[(i + 1) % n];
                if (a.y <= sy && b.y > sy) || (b.y <= sy && a.y > sy) {
                    let t = (sy - a.y) / (b.y - a.y);
                    out.push(a.x + t * (b.x - a.x));
                }
            }
        };

        scan_ring(&poly.outer, &mut xs);
        for hole in &poly.holes {
            scan_ring(hole, &mut xs);
        }

        if xs.len() < 2 {
            continue;
        }
        xs.sort_by(|a, b| a.total_cmp(b));

        let row_off = y * TILE_PX * 4;
        let row = &mut fb[row_off..row_off + TILE_PX * 4];
        let mut i = 0usize;
        while i + 1 < xs.len() {
            let sx0 = (xs[i].ceil() as isize).clamp(0, TILE_PX as isize) as usize;
            let sx1 = (xs[i + 1].floor() as isize).clamp(0, TILE_PX as isize) as usize;
            if sx1 > sx0 {
                blend_span_relaxed(row, sx0, sx1, color[0], color[1], color[2], color[3]);
            }
            i += 2;
        }
    }
}

fn draw_capsule_segment(fb: &mut [u8], a: Vec2, b: Vec2, radius: f32, color: [u8; 4]) {
    let min_x = (a.x.min(b.x) - radius - 1.0).floor() as isize;
    let max_x = (a.x.max(b.x) + radius + 1.0).ceil() as isize;
    let min_y = (a.y.min(b.y) - radius - 1.0).floor() as isize;
    let max_y = (a.y.max(b.y) + radius + 1.0).ceil() as isize;

    let x0 = min_x.clamp(0, TILE_PX as isize - 1) as usize;
    let x1 = max_x.clamp(0, TILE_PX as isize - 1) as usize;
    let y0 = min_y.clamp(0, TILE_PX as isize - 1) as usize;
    let y1 = max_y.clamp(0, TILE_PX as isize - 1) as usize;

    let ab = b - a;
    let ab2 = ab.length_squared().max(1e-6);
    let r_outer = radius + 0.75;
    let r_outer2 = r_outer * r_outer;

    for y in y0..=y1 {
        let py = y as f32 + 0.5;
        for x in x0..=x1 {
            let px = x as f32 + 0.5;
            let ap = Vec2::new(px - a.x, py - a.y);
            let t = (ap.dot(ab) / ab2).clamp(0.0, 1.0);
            let closest = a + ab * t;
            let d2 = (Vec2::new(px, py) - closest).length_squared();
            if d2 <= r_outer2 {
                let d = d2.sqrt();
                let cov = (radius + 0.5 - d).clamp(0.0, 1.0);
                let alpha = (cov * color[3] as f32) as u8;
                if alpha > 0 {
                    let off = (y * TILE_PX + x) * 4;
                    let row = &mut fb[off - x * 4..off - x * 4 + TILE_PX * 4];
                    blend_span_relaxed(row, x, x + 1, color[0], color[1], color[2], alpha);
                }
            }
        }
    }
}

pub fn render_tile(scene: &DecodedScene, labels: &[LabelBox]) -> Vec<u8> {
    let mut fb = vec![0u8; TILE_PX * TILE_PX * 4];
    // Warm map background (#f2efe9)
    for chunk in fb.chunks_exact_mut(4) {
        chunk[0] = 242;
        chunk[1] = 239;
        chunk[2] = 233;
        chunk[3] = 255;
    }

    // 1. Landuse & Water polygons
    for poly in &scene.polygons {
        if poly.layer_kind == 1 {
            fill_polygon_even_odd(&mut fb, poly, [203, 230, 163, 255]);
        }
    }
    for poly in &scene.polygons {
        if poly.layer_kind == 0 {
            fill_polygon_even_odd(&mut fb, poly, [170, 211, 223, 255]);
        }
    }

    // 2. Buildings with height-dependent shading
    for poly in &scene.polygons {
        if poly.layer_kind == 2 {
            let shade = (224 - (poly.height as i32).min(40)).clamp(170, 230) as u8;
            fill_polygon_even_odd(&mut fb, poly, [shade, shade.saturating_sub(8), shade.saturating_sub(14), 255]);
        }
    }

    // 3. Road casings & cores
    for road in &scene.roads {
        let (casing_r, core_r, casing_col, core_col) = match road.class {
            RoadClass::Motorway => (6.0, 4.4, [215, 100, 80, 255], [248, 178, 128, 255]),
            RoadClass::Primary => (4.5, 3.2, [210, 145, 70, 255], [253, 215, 150, 255]),
            RoadClass::Secondary => (3.5, 2.3, [190, 190, 180, 255], [247, 250, 191, 255]),
            RoadClass::Residential => (2.4, 1.5, [196, 196, 196, 255], [255, 255, 255, 255]),
        };
        for w in road.points.windows(2) {
            draw_capsule_segment(&mut fb, w[0], w[1], casing_r, casing_col);
        }
        for w in road.points.windows(2) {
            draw_capsule_segment(&mut fb, w[0], w[1], core_r, core_col);
        }
    }

    // 4. Placed label halos + glyph strokes
    for lbl in labels {
        let x0 = (lbl.x0.floor() as isize).clamp(0, TILE_PX as isize - 1) as usize;
        let x1 = (lbl.x1.ceil() as isize).clamp(0, TILE_PX as isize) as usize;
        let y0 = (lbl.y0.floor() as isize).clamp(0, TILE_PX as isize - 1) as usize;
        let y1 = (lbl.y1.ceil() as isize).clamp(0, TILE_PX as isize - 1) as usize;
        let text_col = if lbl.is_road {
            [52, 60, 72, 235]
        } else {
            [36, 44, 54, 240]
        };
        for y in y0..=y1 {
            let row_off = y * TILE_PX * 4;
            let row = &mut fb[row_off..row_off + TILE_PX * 4];
            if x1 > x0 {
                // Soft white halo pill
                blend_span_relaxed(row, x0, x1, 255, 255, 255, 165);
                // Simulated glyph centerline bar
                if y >= y0 + 4 && y + 4 <= y1 && x0 + 3 < x1.saturating_sub(3) {
                    blend_span_relaxed(row, x0 + 3, x1 - 3, text_col[0], text_col[1], text_col[2], text_col[3]);
                }
            }
        }
    }

    fb
}
