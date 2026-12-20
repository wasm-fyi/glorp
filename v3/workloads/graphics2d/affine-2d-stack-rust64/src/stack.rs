use kurbo::{Affine, Point, Rect};

pub const MAX_STACK_DEPTH: usize = 16;

pub struct AffineStack {
    frames: [Affine; MAX_STACK_DEPTH],
    depth: usize,
}

impl AffineStack {
    pub const fn new() -> Self {
        Self {
            frames: [Affine::IDENTITY; MAX_STACK_DEPTH],
            depth: 1,
        }
    }

    #[inline]
    pub fn reset(&mut self) {
        self.frames[0] = Affine::IDENTITY;
        self.depth = 1;
    }

    #[inline]
    pub fn depth(&self) -> usize {
        self.depth
    }

    #[inline]
    pub fn top(&self) -> Affine {
        self.frames[self.depth - 1]
    }

    #[inline]
    pub fn push(&mut self) -> bool {
        if self.depth >= MAX_STACK_DEPTH {
            return false;
        }
        self.frames[self.depth] = self.frames[self.depth - 1];
        self.depth += 1;
        true
    }

    #[inline]
    pub fn pop(&mut self) -> bool {
        if self.depth <= 1 {
            return false;
        }
        self.depth -= 1;
        true
    }

    #[inline]
    pub fn concat(&mut self, m: Affine) {
        let idx = self.depth - 1;
        self.frames[idx] = self.frames[idx] * m;
    }

    #[inline]
    pub fn translate(&mut self, dx: f64, dy: f64) {
        self.concat(Affine::translate((dx, dy)));
    }

    #[inline]
    pub fn rotate(&mut self, angle: f64) {
        self.concat(Affine::rotate(angle));
    }

    #[inline]
    pub fn scale(&mut self, sx: f64, sy: f64) {
        self.concat(Affine::scale_non_uniform(sx, sy));
    }

    #[inline]
    pub fn skew(&mut self, kx: f64, ky: f64) {
        self.concat(Affine::skew(kx, ky));
    }

    #[inline]
    pub fn determinant(&self) -> f64 {
        self.top().determinant()
    }

    /// Invert the current 3x2 matrix via explicit determinant check.
    #[inline]
    pub fn try_inverse(&self) -> Option<Affine> {
        let m = self.top();
        let det = m.determinant();
        if det.abs() < 1e-12 || !det.is_finite() {
            return None;
        }
        let inv = m.inverse();
        if inv.is_finite() {
            Some(inv)
        } else {
            None
        }
    }

    #[inline]
    pub fn map_point(&self, local: Point) -> Point {
        self.top() * local
    }

    #[inline]
    pub fn map_aabb(&self, local_rect: Rect) -> Rect {
        self.top().transform_rect_bbox(local_rect)
    }

    pub fn inverse_hit_rect(&self, world_pt: Point, local_rect: Rect) -> Option<Point> {
        // Fast world-space AABB reject before matrix inversion
        let bbox = self.map_aabb(local_rect);
        if !bbox.contains(world_pt) {
            return None;
        }
        let inv = self.try_inverse()?;
        let local = inv * world_pt;
        if local_rect.contains(local) {
            Some(local)
        } else {
            None
        }
    }

    pub fn inverse_hit_circle(&self, world_pt: Point, center: Point, radius: f64) -> Option<Point> {
        let inv = self.try_inverse()?;
        let local = inv * world_pt;
        let dx = local.x - center.x;
        let dy = local.y - center.y;
        if dx * dx + dy * dy <= radius * radius {
            Some(local)
        } else {
            None
        }
    }
}
