#[derive(Copy, Clone)]
pub struct Aabb2 {
    pub cx: f32,
    pub cy: f32,
    pub hx: f32,
    pub hy: f32,
}

impl Aabb2 {
    #[inline(always)]
    pub const fn zero() -> Self {
        Self { cx: 0.0, cy: 0.0, hx: 0.0, hy: 0.0 }
    }

    #[inline(always)]
    pub fn overlaps(&self, other: &Aabb2) -> bool {
        let dx = if self.cx >= other.cx { self.cx - other.cx } else { other.cx - self.cx };
        let dy = if self.cy >= other.cy { self.cy - other.cy } else { other.cy - self.cy };
        dx <= (self.hx + other.hx) && dy <= (self.hy + other.hy)
    }

    #[inline(always)]
    pub fn overlaps_square(&self, sq_cx: f32, sq_cy: f32, sq_half: f32) -> bool {
        let dx = if self.cx >= sq_cx { self.cx - sq_cx } else { sq_cx - self.cx };
        let dy = if self.cy >= sq_cy { self.cy - sq_cy } else { sq_cy - self.cy };
        dx <= (self.hx + sq_half) && dy <= (self.hy + sq_half)
    }

    #[inline(always)]
    pub fn max_half(&self) -> f32 {
        if self.hx >= self.hy { self.hx } else { self.hy }
    }

    #[inline]
    pub fn ray_intersect(&self, ox: f32, oy: f32, inv_dx: f32, inv_dy: f32, max_t: f32) -> Option<f32> {
        let min_x = self.cx - self.hx;
        let max_x = self.cx + self.hx;
        let min_y = self.cy - self.hy;
        let max_y = self.cy + self.hy;

        let tx1 = (min_x - ox) * inv_dx;
        let tx2 = (max_x - ox) * inv_dx;
        let mut tmin = if tx1 < tx2 { tx1 } else { tx2 };
        let mut tmax = if tx1 > tx2 { tx1 } else { tx2 };

        let ty1 = (min_y - oy) * inv_dy;
        let ty2 = (max_y - oy) * inv_dy;
        let tymin = if ty1 < ty2 { ty1 } else { ty2 };
        let tymax = if ty1 > ty2 { ty1 } else { ty2 };

        if tymin > tmin { tmin = tymin; }
        if tymax < tmax { tmax = tymax; }

        if tmax >= 0.0 && tmax >= tmin && tmin <= max_t {
            Some(if tmin >= 0.0 { tmin } else { 0.0 })
        } else {
            None
        }
    }
}
