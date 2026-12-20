use libm::{fabs, sqrt};

#[derive(Clone, Copy, Debug)]
pub struct Point2D {
    pub x: f64,
    pub y: f64,
}

impl Point2D {
    #[inline(always)]
    pub const fn new(x: f64, y: f64) -> Self {
        Self { x, y }
    }

    #[inline(always)]
    pub fn dist_sq(self, other: Self) -> f64 {
        let dx = self.x - other.x;
        let dy = self.y - other.y;
        dx * dx + dy * dy
    }
}

#[derive(Clone, Copy, Debug)]
pub struct ClipRect {
    pub xmin: f64,
    pub ymin: f64,
    pub xmax: f64,
    pub ymax: f64,
}

impl ClipRect {
    #[inline(always)]
    pub const fn new(xmin: f64, ymin: f64, xmax: f64, ymax: f64) -> Self {
        Self { xmin, ymin, xmax, ymax }
    }

    #[inline(always)]
    pub fn contains_eps(self, p: Point2D, eps: f64) -> bool {
        p.x >= self.xmin - eps
            && p.x <= self.xmax + eps
            && p.y >= self.ymin - eps
            && p.y <= self.ymax + eps
    }
}

pub fn signed_area(poly: &[Point2D]) -> f64 {
    if poly.len() < 3 {
        return 0.0;
    }
    let mut sum = 0.0;
    let mut prev = poly[poly.len() - 1];
    for &cur in poly {
        sum += prev.x * cur.y - cur.x * prev.y;
        prev = cur;
    }
    0.5 * sum
}

pub fn perimeter(poly: &[Point2D]) -> f64 {
    if poly.len() < 2 {
        return 0.0;
    }
    let mut total = 0.0;
    let mut prev = poly[poly.len() - 1];
    for &cur in poly {
        let dx = cur.x - prev.x;
        let dy = cur.y - prev.y;
        total += sqrt(dx * dx + dy * dy);
        prev = cur;
    }
    total
}

pub fn bounding_box(poly: &[Point2D]) -> (f64, f64, f64, f64) {
    if poly.is_empty() {
        return (0.0, 0.0, 0.0, 0.0);
    }
    let mut min_x = poly[0].x;
    let mut min_y = poly[0].y;
    let mut max_x = poly[0].x;
    let mut max_y = poly[0].y;
    for &p in &poly[1..] {
        if p.x < min_x { min_x = p.x; }
        if p.y < min_y { min_y = p.y; }
        if p.x > max_x { max_x = p.x; }
        if p.y > max_y { max_y = p.y; }
    }
    let _ = fabs(max_x - min_x);
    (min_x, min_y, max_x, max_y)
}
