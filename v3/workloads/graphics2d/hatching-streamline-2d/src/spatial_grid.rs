use core::arch::wasm32::*;
use glam::Vec2;
use smallvec::SmallVec;

use crate::tensor_field::DOMAIN_SIZE;

#[derive(Clone, Copy)]
pub struct GridPt {
    pub pos: Vec2,
    pub stream_id: u32,
}

pub struct SpatialGrid {
    pub dim: usize,
    pub cell_size: f32,
    pub buckets: Vec<SmallVec<[GridPt; 8]>>,
}

impl SpatialGrid {
    pub fn new(d_sep: f32) -> Self {
        let dim = ((DOMAIN_SIZE / d_sep).ceil() as usize).max(4);
        let cell_size = DOMAIN_SIZE / dim as f32;
        Self {
            dim,
            cell_size,
            buckets: vec![SmallVec::new(); dim * dim],
        }
    }

    #[inline]
    fn cell_coords(&self, p: Vec2) -> (isize, isize) {
        let cx = (p.x / self.cell_size).floor() as isize;
        let cy = (p.y / self.cell_size).floor() as isize;
        (
            cx.clamp(0, self.dim as isize - 1),
            cy.clamp(0, self.dim as isize - 1),
        )
    }

    pub fn insert(&mut self, pos: Vec2, stream_id: u32) {
        let (cx, cy) = self.cell_coords(pos);
        let idx = (cy as usize) * self.dim + (cx as usize);
        self.buckets[idx].push(GridPt { pos, stream_id });
    }

    /// Returns true if `pos` is at least `min_dist` away from all points (optionally skipping `ignore_id`).
    pub fn is_clear(&self, pos: Vec2, min_dist: f32, ignore_id: Option<u32>) -> bool {
        let min_d2 = min_dist * min_dist;
        let (cx, cy) = self.cell_coords(pos);
        let x0 = (cx - 1).max(0) as usize;
        let y0 = (cy - 1).max(0) as usize;
        let x1 = (cx + 1).min(self.dim as isize - 1) as usize;
        let y1 = (cy + 1).min(self.dim as isize - 1) as usize;

        let vpx = f32x4_splat(pos.x);
        let vpy = f32x4_splat(pos.y);
        let vmin_d2 = f32x4_splat(min_d2);

        for gy in y0..=y1 {
            let row = gy * self.dim;
            for gx in x0..=x1 {
                let b = &self.buckets[row + gx];
                let n = b.len();
                let mut i = 0usize;
                if ignore_id.is_none() {
                    while i + 4 <= n {
                        let bx = f32x4(b[i].pos.x, b[i + 1].pos.x, b[i + 2].pos.x, b[i + 3].pos.x);
                        let by = f32x4(b[i].pos.y, b[i + 1].pos.y, b[i + 2].pos.y, b[i + 3].pos.y);
                        let dx = f32x4_sub(bx, vpx);
                        let dy = f32x4_sub(by, vpy);
                        let d2 = f32x4_relaxed_madd(dx, dx, f32x4_mul(dy, dy));
                        if i32x4_bitmask(f32x4_lt(d2, vmin_d2)) != 0 {
                            return false;
                        }
                        i += 4;
                    }
                }
                while i < n {
                    let pt = b[i];
                    if Some(pt.stream_id) != ignore_id {
                        let d2 = pt.pos.distance_squared(pos);
                        if d2 < min_d2 {
                            return false;
                        }
                    }
                    i += 1;
                }
            }
        }
        true
    }
}
