use kurbo::{Affine, BezPath, Point, Rect, RoundedRect, Shape};

pub fn make_star_path(cx: f64, cy: f64, outer_r: f64, inner_r: f64, points: usize, rot: f64) -> BezPath {
    let mut path = BezPath::new();
    let total = points * 2;
    for i in 0..total {
        let angle = rot + (i as f64) * core::f64::consts::PI / (points as f64);
        let r = if i % 2 == 0 { outer_r } else { inner_r };
        let p = Point::new(cx + r * libm::cos(angle), cy + r * libm::sin(angle));
        if i == 0 {
            path.move_to(p);
        } else {
            path.line_to(p);
        }
    }
    path.close_path();
    path
}

pub fn make_cubic_rosette(cx: f64, cy: f64, radius: f64, petals: usize) -> BezPath {
    let mut path = BezPath::new();
    let steps = petals * 3;
    for i in 0..steps {
        let a0 = (i as f64) * 2.0 * core::f64::consts::PI / (steps as f64);
        let a1 = ((i + 1) as f64) * 2.0 * core::f64::consts::PI / (steps as f64);
        let r0 = radius * (0.65 + 0.35 * libm::cos(a0 * petals as f64));
        let r1 = radius * (0.65 + 0.35 * libm::cos(a1 * petals as f64));
        let p0 = Point::new(cx + r0 * libm::cos(a0), cy + r0 * libm::sin(a0));
        let p3 = Point::new(cx + r1 * libm::cos(a1), cy + r1 * libm::sin(a1));
        let am = 0.5 * (a0 + a1);
        let rm = radius * (0.72 + 0.42 * libm::sin(am * petals as f64));
        let p1 = Point::new(cx + rm * libm::cos(a0 + 0.12), cy + rm * libm::sin(a0 + 0.12));
        let p2 = Point::new(cx + rm * libm::cos(a1 - 0.12), cy + rm * libm::sin(a1 - 0.12));
        if i == 0 {
            path.move_to(p0);
        }
        path.curve_to(p1, p2, p3);
    }
    path.close_path();
    path
}

pub fn make_bezier_ribbon(cx: f64, cy: f64, scale: f64) -> BezPath {
    let mut path = BezPath::new();
    let xf = Affine::translate((cx, cy)) * Affine::scale(scale) * Affine::rotate(0.42);
    path.move_to((-1.0, -0.4));
    path.curve_to((-0.3, -1.2), (0.5, 1.1), (1.0, -0.2));
    path.curve_to((1.2, 0.5), (0.4, 1.0), (0.0, 0.4));
    path.curve_to((-0.5, -0.3), (-0.9, 0.9), (-1.0, 0.2));
    path.close_path();
    xf * path
}

pub fn make_rounded_frame(x0: f64, y0: f64, x1: f64, y1: f64, rad: f64) -> BezPath {
    let rr = RoundedRect::from_rect(Rect::new(x0, y0, x1, y1), rad);
    let mut p = BezPath::new();
    for el in rr.path_elements(0.1) {
        p.push(el);
    }
    // Inner cutout for even-odd / non-zero hole test
    let inner = RoundedRect::from_rect(Rect::new(x0 + 14.0, y0 + 14.0, x1 - 14.0, y1 - 14.0), rad * 0.5);
    for el in inner.path_elements(0.1) {
        p.push(el);
    }
    p
}
