use core::arch::wasm32::*;
use std::cmp::Ordering;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct IPoint {
    pub x: i64,
    pub y: i64,
}

impl IPoint {
    #[inline]
    pub const fn new(x: i64, y: i64) -> Self {
        Self { x, y }
    }
}

#[derive(Clone, Copy, Debug)]
pub struct InputSegment {
    pub a: IPoint,
    pub b: IPoint,
    pub poly_id: u8, // 0 = Poly A, 1 = Poly B
    pub dir: i8,     // +1 or -1 orientation
}

#[inline]
pub fn orient2d(a: IPoint, b: IPoint, c: IPoint) -> i128 {
    let abx = (b.x - a.x) as i128;
    let aby = (b.y - a.y) as i128;
    let acx = (c.x - a.x) as i128;
    let acy = (c.y - a.y) as i128;
    abx * acy - aby * acx
}

#[inline]
pub fn dot128(ax: i64, ay: i64, bx: i64, by: i64) -> i128 {
    (ax as i128) * (bx as i128) + (ay as i128) * (by as i128)
}

#[inline]
fn round_div_nearest(num: i128, den: i128) -> i64 {
    debug_assert!(den != 0);
    let (n, d) = if den < 0 { (-num, -den) } else { (num, den) };
    if n >= 0 {
        ((n + d / 2) / d) as i64
    } else {
        -((-n + d / 2) / d) as i64
    }
}

/// Exact segment-segment intersection rounded to integer hot pixel(s).
/// Returns None if disjoint, Some(p) for proper/endpoint crossing, or collinear overlap endpoints.
pub fn exact_intersection_hot_pixels(
    a: IPoint,
    b: IPoint,
    c: IPoint,
    d: IPoint,
    out: &mut Vec<IPoint>,
) {
    let min_ax = a.x.min(b.x);
    let max_ax = a.x.max(b.x);
    let min_ay = a.y.min(b.y);
    let max_ay = a.y.max(b.y);
    let min_cx = c.x.min(d.x);
    let max_cx = c.x.max(d.x);
    let min_cy = c.y.min(d.y);
    let max_cy = c.y.max(d.y);

    if max_ax < min_cx || max_cx < min_ax || max_ay < min_cy || max_cy < min_ay {
        return;
    }

    let dx1 = (b.x - a.x) as i128;
    let dy1 = (b.y - a.y) as i128;
    let dx2 = (d.x - c.x) as i128;
    let dy2 = (d.y - c.y) as i128;

    let denom = dx1 * dy2 - dy1 * dx2;
    let acx = (c.x - a.x) as i128;
    let acy = (c.y - a.y) as i128;

    if denom != 0 {
        let t_num = acx * dy2 - acy * dx2;
        let u_num = acx * dy1 - acy * dx1;
        let in_01 = if denom > 0 {
            t_num >= 0 && t_num <= denom && u_num >= 0 && u_num <= denom
        } else {
            t_num <= 0 && t_num >= denom && u_num <= 0 && u_num >= denom
        };
        if in_01 {
            let ix_num = (a.x as i128) * denom + t_num * dx1;
            let iy_num = (a.y as i128) * denom + t_num * dy1;
            out.push(IPoint::new(
                round_div_nearest(ix_num, denom),
                round_div_nearest(iy_num, denom),
            ));
        }
    } else {
        // Collinear check: ac x (b - a) == 0
        if acx * dy1 - acy * dx1 == 0 {
            let on_seg = |p: IPoint, s0: IPoint, s1: IPoint| -> bool {
                p.x >= s0.x.min(s1.x)
                    && p.x <= s0.x.max(s1.x)
                    && p.y >= s0.y.min(s1.y)
                    && p.y <= s0.y.max(s1.y)
            };
            if on_seg(a, c, d) {
                out.push(a);
            }
            if on_seg(b, c, d) {
                out.push(b);
            }
            if on_seg(c, a, b) {
                out.push(c);
            }
            if on_seg(d, a, b) {
                out.push(d);
            }
        }
    }
}

/// 4-wide Wasm 3.0 relaxed-SIMD AABB overlap test against a query segment box.
/// Returns a 4-bit mask where bit k=1 indicates candidate segment k overlaps `q`.
#[inline]
pub fn simd_cull_aabb4(
    q_min_x: f32,
    q_min_y: f32,
    q_max_x: f32,
    q_max_y: f32,
    c_min_x: [f32; 4],
    c_min_y: [f32; 4],
    c_max_x: [f32; 4],
    c_max_y: [f32; 4],
) -> i32 {
    let vq_min_x = f32x4_splat(q_min_x);
    let vq_min_y = f32x4_splat(q_min_y);
    let vq_max_x = f32x4_splat(q_max_x);
    let vq_max_y = f32x4_splat(q_max_y);

    let vc_min_x = f32x4(c_min_x[0], c_min_x[1], c_min_x[2], c_min_x[3]);
    let vc_min_y = f32x4(c_min_y[0], c_min_y[1], c_min_y[2], c_min_y[3]);
    let vc_max_x = f32x4(c_max_x[0], c_max_x[1], c_max_x[2], c_max_x[3]);
    let vc_max_y = f32x4(c_max_y[0], c_max_y[1], c_max_y[2], c_max_y[3]);

    let ix0 = f32x4_relaxed_max(vq_min_x, vc_min_x);
    let ix1 = f32x4_relaxed_min(vq_max_x, vc_max_x);
    let iy0 = f32x4_relaxed_max(vq_min_y, vc_min_y);
    let iy1 = f32x4_relaxed_min(vq_max_y, vc_max_y);

    let overlap = v128_and(f32x4_le(ix0, ix1), f32x4_le(iy0, iy1));
    let ones = i32x4_splat(1);
    let zero = i32x4_splat(0);
    let selected = i32x4_relaxed_laneselect(ones, zero, overlap);
    i32x4_bitmask(i32x4_ne(selected, zero)) as i32
}

/// Exact test whether segment `(a, b)` intersects the half-open unit pixel `[h.x - 0.5, h.x + 0.5]^2`
/// (with closed boundary on integer 2*h +/- 1 scaled grid).
pub fn segment_intersects_hot_pixel(a: IPoint, b: IPoint, h: IPoint) -> bool {
    // Scale by 2 so pixel square is [2*hx - 1, 2*hx + 1] x [2*hy - 1, 2*hy + 1]
    let ax = (a.x as i128) * 2;
    let ay = (a.y as i128) * 2;
    let bx = (b.x as i128) * 2;
    let by = (b.y as i128) * 2;

    let min_x = (h.x as i128) * 2 - 1;
    let max_x = (h.x as i128) * 2 + 1;
    let min_y = (h.y as i128) * 2 - 1;
    let max_y = (h.y as i128) * 2 + 1;

    // Quick AABB reject
    if ax.max(bx) < min_x || ax.min(bx) > max_x || ay.max(by) < min_y || ay.min(by) > max_y {
        return false;
    }

    // Exact Liang-Barsky parametric clipping against [min_x, max_x] x [min_y, max_y]
    let dx = bx - ax;
    let dy = by - ay;
    let mut t0_num = 0i128;
    let mut t0_den = 1i128;
    let mut t1_num = 1i128;
    let mut t1_den = 1i128;

    let edges = [
        (-dx, ax - min_x),
        (dx, max_x - ax),
        (-dy, ay - min_y),
        (dy, max_y - ay),
    ];

    for (p, q) in edges {
        if p == 0 {
            if q < 0 {
                return false;
            }
        } else if p < 0 {
            // t >= q / p = (-q) / (-p)
            let rn = -q;
            let rd = -p;
            if rn * t0_den > t0_num * rd {
                t0_num = rn;
                t0_den = rd;
            }
        } else {
            // t <= q / p
            if q * t1_den < t1_num * p {
                t1_num = q;
                t1_den = p;
            }
        }
        if t0_num * t1_den > t1_num * t0_den {
            return false;
        }
    }
    true
}

/// Exact rational angular comparator for vector `(dx, dy)` in [0, 2*pi) starting at +X CCW.
pub fn cmp_angle(ax: i64, ay: i64, bx: i64, by: i64) -> Ordering {
    let half_a = (ay < 0) || (ay == 0 && ax < 0);
    let half_b = (by < 0) || (by == 0 && bx < 0);
    if half_a != half_b {
        return half_a.cmp(&half_b);
    }
    let cross = (ax as i128) * (by as i128) - (ay as i128) * (bx as i128);
    if cross > 0 {
        Ordering::Less
    } else if cross < 0 {
        Ordering::Greater
    } else {
        Ordering::Equal
    }
}

/// Check if two snapped integer segments cross strictly in their interiors.
pub fn segments_cross_interior(a: IPoint, b: IPoint, c: IPoint, d: IPoint) -> bool {
    if a == c || a == d || b == c || b == d {
        return false;
    }
    let o1 = orient2d(a, b, c);
    let o2 = orient2d(a, b, d);
    let o3 = orient2d(c, d, a);
    let o4 = orient2d(c, d, b);
    ((o1 > 0 && o2 < 0) || (o1 < 0 && o2 > 0)) && ((o3 > 0 && o4 < 0) || (o3 < 0 && o4 > 0))
}
