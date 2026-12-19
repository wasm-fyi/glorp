use crate::geom_decode::{DecodedPoi, DecodedRoad, RoadClass};
use core::arch::wasm32::*;
use glam::Vec2;

#[derive(Clone, Copy, Debug)]
pub struct LabelBox {
    pub x0: f32,
    pub y0: f32,
    pub x1: f32,
    pub y1: f32,
    pub angle: f32,
    pub priority: i32,
    pub is_road: bool,
    pub glyph_count: usize,
}

/// Spatial collision grid (64x64 cells over 512x512 tile = 8x8 px per cell) +
/// exact 4-wide relaxed-SIMD AABB overlap testing against placed labels.
pub struct LabelCollisionGrid {
    cell_bits: Vec<u64>, // 64 rows * 64 cols (stored as 64 u64 row bitmasks)
    placed_x0: Vec<f32>,
    placed_y0: Vec<f32>,
    placed_x1: Vec<f32>,
    placed_y1: Vec<f32>,
    pub placed: Vec<LabelBox>,
    tile_size: f32,
}

impl LabelCollisionGrid {
    pub fn new(tile_size: f32) -> Self {
        Self {
            cell_bits: vec![0u64; 64],
            placed_x0: Vec::new(),
            placed_y0: Vec::new(),
            placed_x1: Vec::new(),
            placed_y1: Vec::new(),
            placed: Vec::new(),
            tile_size,
        }
    }

    #[inline]
    fn fast_coarse_clear(&self, x0: f32, y0: f32, x1: f32, y1: f32) -> bool {
        let cell = self.tile_size / 64.0;
        let cx0 = ((x0 / cell).floor() as i32).clamp(0, 63) as u32;
        let cy0 = ((y0 / cell).floor() as i32).clamp(0, 63) as usize;
        let cx1 = ((x1 / cell).floor() as i32).clamp(0, 63) as u32;
        let cy1 = ((y1 / cell).floor() as i32).clamp(0, 63) as usize;
        let width = cx1 - cx0 + 1;
        let row_mask = if width >= 64 {
            u64::MAX
        } else {
            ((1u64 << width) - 1) << cx0
        };
        for r in cy0..=cy1 {
            if (self.cell_bits[r] & row_mask) != 0 {
                return false;
            }
        }
        true
    }

    #[inline]
    fn mark_coarse(&mut self, x0: f32, y0: f32, x1: f32, y1: f32) {
        let cell = self.tile_size / 64.0;
        let cx0 = ((x0 / cell).floor() as i32).clamp(0, 63) as u32;
        let cy0 = ((y0 / cell).floor() as i32).clamp(0, 63) as usize;
        let cx1 = ((x1 / cell).floor() as i32).clamp(0, 63) as u32;
        let cy1 = ((y1 / cell).floor() as i32).clamp(0, 63) as usize;
        let width = cx1 - cx0 + 1;
        let row_mask = if width >= 64 {
            u64::MAX
        } else {
            ((1u64 << width) - 1) << cx0
        };
        for r in cy0..=cy1 {
            self.cell_bits[r] |= row_mask;
        }
    }

    /// Check exact 4-wide AABB overlap using Wasm 3.0 relaxed-SIMD.
    pub fn collides(&self, x0: f32, y0: f32, x1: f32, y1: f32) -> bool {
        if x0 < 4.0 || y0 < 4.0 || x1 > self.tile_size - 4.0 || y1 > self.tile_size - 4.0 {
            return true;
        }
        if self.fast_coarse_clear(x0, y0, x1, y1) {
            return false;
        }

        let n = self.placed_x0.len();
        let mut i = 0usize;
        unsafe {
            let vx0 = f32x4_splat(x0);
            let vy0 = f32x4_splat(y0);
            let vx1 = f32x4_splat(x1);
            let vy1 = f32x4_splat(y1);
            let zero = i32x4_splat(0);
            let ones = i32x4_splat(1);

            while i + 4 <= n {
                let px0 = v128_load(self.placed_x0.as_ptr().add(i) as *const v128);
                let py0 = v128_load(self.placed_y0.as_ptr().add(i) as *const v128);
                let px1 = v128_load(self.placed_x1.as_ptr().add(i) as *const v128);
                let py1 = v128_load(self.placed_y1.as_ptr().add(i) as *const v128);

                // Overlap if max(x0, px0) < min(x1, px1) && max(y0, py0) < min(y1, py1)
                let ix0 = f32x4_relaxed_max(vx0, px0);
                let ix1 = f32x4_relaxed_min(vx1, px1);
                let iy0 = f32x4_relaxed_max(vy0, py0);
                let iy1 = f32x4_relaxed_min(vy1, py1);

                let ox = f32x4_lt(ix0, ix1);
                let oy = f32x4_lt(iy0, iy1);
                let hit = v128_and(ox, oy);
                let bits = i32x4_relaxed_laneselect(ones, zero, hit);
                if i32x4_bitmask(i32x4_ne(bits, zero)) != 0 {
                    return true;
                }
                i += 4;
            }
        }

        while i < n {
            if x0 < self.placed_x1[i]
                && x1 > self.placed_x0[i]
                && y0 < self.placed_y1[i]
                && y1 > self.placed_y0[i]
            {
                return true;
            }
            i += 1;
        }
        false
    }

    pub fn try_insert(&mut self, label: LabelBox) -> bool {
        if self.collides(label.x0, label.y0, label.x1, label.y1) {
            return false;
        }
        self.mark_coarse(label.x0, label.y0, label.x1, label.y1);
        self.placed_x0.push(label.x0);
        self.placed_y0.push(label.y0);
        self.placed_x1.push(label.x1);
        self.placed_y1.push(label.y1);
        self.placed.push(label);
        true
    }
}

pub fn place_labels(
    roads: &[DecodedRoad],
    pois: &[DecodedPoi],
    tile_size: f32,
) -> (Vec<LabelBox>, usize) {
    let mut grid = LabelCollisionGrid::new(tile_size);
    let mut rejected = 0usize;

    // 1. Place road labels along midpoints of highest-class roads first
    let mut road_order: Vec<usize> = (0..roads.len()).collect();
    road_order.sort_by_key(|&i| match roads[i].class {
        RoadClass::Motorway => 0,
        RoadClass::Primary => 1,
        RoadClass::Secondary => 2,
        RoadClass::Residential => 3,
    });

    for &idx in &road_order {
        let road = &roads[idx];
        if road.name.is_empty() || road.points.len() < 2 {
            continue;
        }
        let w = (road.name.len() as f32 * 5.8 + 8.0).min(110.0);
        let h = 13.0f32;
        let mut placed_this = false;
        for seg_idx in 0..(road.points.len() - 1) {
            let a = road.points[seg_idx];
            let b = road.points[seg_idx + 1];
            let d = b - a;
            let len = d.length();
            if len < w * 0.6 {
                continue;
            }
            let mid = (a + b) * 0.5;
            let angle = d.y.atan2(d.x);
            let cand = LabelBox {
                x0: mid.x - w * 0.5,
                y0: mid.y - h * 0.5,
                x1: mid.x + w * 0.5,
                y1: mid.y + h * 0.5,
                angle,
                priority: 10,
                is_road: true,
                glyph_count: road.name.len(),
            };
            if grid.try_insert(cand) {
                placed_this = true;
                break;
            }
        }
        if !placed_this {
            rejected += 1;
        }
    }

    // 2. Sort POIs by rank ascending (rank 1 = highest priority) and try 8 anchor offsets
    let mut poi_order: Vec<usize> = (0..pois.len()).collect();
    poi_order.sort_by(|&a, &b| pois[a].rank.cmp(&pois[b].rank).then(pois[a].id.cmp(&pois[b].id)));

    let offsets: [(f32, f32); 8] = [
        (8.0, -7.0),
        (-1.0, -7.0),
        (8.0, 9.0),
        (-1.0, 9.0),
        (0.0, -16.0),
        (0.0, 14.0),
        (12.0, 0.0),
        (-12.0, 0.0),
    ];

    for &idx in &poi_order {
        let poi = &pois[idx];
        let w = (poi.name.len() as f32 * 5.6 + 10.0).min(108.0);
        let h = 14.0f32;
        let mut placed_this = false;
        for &(ox, oy) in &offsets {
            let cx = if ox < 0.0 {
                poi.pos.x + ox - w
            } else if ox == 0.0 {
                poi.pos.x - w * 0.5
            } else {
                poi.pos.x + ox
            };
            let cy = poi.pos.y + oy - h * 0.5;
            let cand = LabelBox {
                x0: cx,
                y0: cy,
                x1: cx + w,
                y1: cy + h,
                angle: 0.0,
                priority: poi.rank,
                is_road: false,
                glyph_count: poi.name.len(),
            };
            if grid.try_insert(cand) {
                placed_this = true;
                break;
            }
        }
        if !placed_this {
            rejected += 1;
        }
    }

    // Score average nearest-neighbor separation across placed labels using Vec2
    let _ = Vec2::ZERO;
    (grid.placed, rejected)
}
