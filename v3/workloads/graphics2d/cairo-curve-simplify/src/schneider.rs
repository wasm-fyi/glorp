use core::arch::wasm32::*;
use glam::DVec2;
use smallvec::SmallVec;

#[derive(Clone, Copy)]
pub struct CubicBezier {
    pub p0: DVec2,
    pub p1: DVec2,
    pub p2: DVec2,
    pub p3: DVec2,
}

impl CubicBezier {
    #[inline]
    pub fn eval(&self, t: f64) -> DVec2 {
        let u = 1.0 - t;
        let u2 = u * u;
        let t2 = t * t;
        self.p0 * (u2 * u)
            + self.p1 * (3.0 * u2 * t)
            + self.p2 * (3.0 * u * t2)
            + self.p3 * (t2 * t)
    }

    #[inline]
    pub fn deriv1(&self, t: f64) -> DVec2 {
        let u = 1.0 - t;
        let d0 = (self.p1 - self.p0) * 3.0;
        let d1 = (self.p2 - self.p1) * 3.0;
        let d2 = (self.p3 - self.p2) * 3.0;
        d0 * (u * u) + d1 * (2.0 * u * t) + d2 * (t * t)
    }

    #[inline]
    pub fn deriv2(&self, t: f64) -> DVec2 {
        let u = 1.0 - t;
        let dd0 = (self.p2 - self.p1 * 2.0 + self.p0) * 6.0;
        let dd1 = (self.p3 - self.p2 * 2.0 + self.p1) * 6.0;
        dd0 * u + dd1 * t
    }
}

#[inline]
fn unit_or_zero(v: DVec2) -> DVec2 {
    let len = v.length();
    if len > 1e-12 {
        v / len
    } else {
        DVec2::ZERO
    }
}

fn left_tangent(pts: &[DVec2], end: usize) -> DVec2 {
    unit_or_zero(pts[end + 1] - pts[end])
}

fn right_tangent(pts: &[DVec2], end: usize) -> DVec2 {
    unit_or_zero(pts[end - 1] - pts[end])
}

fn center_tangent(pts: &[DVec2], center: usize) -> DVec2 {
    let v1 = pts[center - 1] - pts[center];
    let v2 = pts[center] - pts[center + 1];
    let avg = (v1 + v2) * 0.5;
    if avg.length_squared() > 1e-16 {
        unit_or_zero(avg)
    } else {
        unit_or_zero(pts[center - 1] - pts[center + 1])
    }
}

fn chord_length_parameterize(pts: &[DVec2]) -> SmallVec<[f64; 64]> {
    let mut u = SmallVec::with_capacity(pts.len());
    u.push(0.0);
    for i in 1..pts.len() {
        let dist = (pts[i] - pts[i - 1]).length();
        u.push(u[i - 1] + dist);
    }
    let total = *u.last().unwrap_or(&0.0);
    if total > 1e-12 {
        for v in &mut u {
            *v /= total;
        }
    }
    u
}

fn generate_bezier(pts: &[DVec2], u: &[f64], t_hat1: DVec2, t_hat2: DVec2) -> CubicBezier {
    let n = pts.len();
    let p0 = pts[0];
    let p3 = pts[n - 1];

    let mut c = [[0.0f64; 2]; 2];
    let mut x = [0.0f64; 2];

    for i in 0..n {
        let t = u[i];
        let omt = 1.0 - t;
        let b0 = omt * omt * omt;
        let b1 = 3.0 * omt * omt * t;
        let b2 = 3.0 * omt * t * t;
        let b3 = t * t * t;

        let a1 = t_hat1 * b1;
        let a2 = t_hat2 * b2;

        c[0][0] += a1.dot(a1);
        c[0][1] += a1.dot(a2);
        c[1][0] = c[0][1];
        c[1][1] += a2.dot(a2);

        let tmp = pts[i] - (p0 * (b0 + b1) + p3 * (b2 + b3));
        x[0] += a1.dot(tmp);
        x[1] += a2.dot(tmp);
    }

    let det_c0_c1 = c[0][0] * c[1][1] - c[1][0] * c[0][1];
    let det_c0_x = c[0][0] * x[1] - c[1][0] * x[0];
    let det_x_c1 = x[0] * c[1][1] - x[1] * c[0][1];

    let mut alpha_l = if det_c0_c1.abs() > 1e-12 {
        det_x_c1 / det_c0_c1
    } else {
        0.0
    };
    let mut alpha_r = if det_c0_c1.abs() > 1e-12 {
        det_c0_x / det_c0_c1
    } else {
        0.0
    };

    let seg_len = (p3 - p0).length();
    let eps = 1e-6 * seg_len;
    if alpha_l < eps || alpha_r < eps {
        let dist = seg_len / 3.0;
        alpha_l = dist;
        alpha_r = dist;
    }

    CubicBezier {
        p0,
        p1: p0 + t_hat1 * alpha_l,
        p2: p3 + t_hat2 * alpha_r,
        p3,
    }
}

/// Wasm 3.0 `relaxed-simd` 4-lane cubic Bernstein error & arc-length kernel
fn compute_max_error_relaxed(pts: &[DVec2], bez: &CubicBezier, u: &[f64]) -> (f64, usize) {
    let n = pts.len();
    let mut max_dist_sq = 0.0f64;
    let mut split_idx = n / 2;

    let p0x = f32x4_splat(bez.p0.x as f32);
    let p0y = f32x4_splat(bez.p0.y as f32);
    let p1x = f32x4_splat(bez.p1.x as f32);
    let p1y = f32x4_splat(bez.p1.y as f32);
    let p2x = f32x4_splat(bez.p2.x as f32);
    let p2y = f32x4_splat(bez.p2.y as f32);
    let p3x = f32x4_splat(bez.p3.x as f32);
    let p3y = f32x4_splat(bez.p3.y as f32);
    let three = f32x4_splat(3.0);
    let one = f32x4_splat(1.0);

    let mut i = 1usize;
    while i + 4 <= n - 1 {
        let vt = f32x4(u[i] as f32, u[i + 1] as f32, u[i + 2] as f32, u[i + 3] as f32);
        let vu = f32x4_sub(one, vt);
        let vu2 = f32x4_mul(vu, vu);
        let vt2 = f32x4_mul(vt, vt);
        let b0 = f32x4_mul(vu2, vu);
        let b1 = f32x4_mul(three, f32x4_mul(vu2, vt));
        let b2 = f32x4_mul(three, f32x4_mul(vu, vt2));
        let b3 = f32x4_mul(vt2, vt);

        // Relaxed FMA Bernstein evaluation across 4 parameter samples simultaneously
        let qx = f32x4_relaxed_madd(p3x, b3,
            f32x4_relaxed_madd(p2x, b2, f32x4_relaxed_madd(p1x, b1, f32x4_mul(p0x, b0))));
        let qy = f32x4_relaxed_madd(p3y, b3,
            f32x4_relaxed_madd(p2y, b2, f32x4_relaxed_madd(p1y, b1, f32x4_mul(p0y, b0))));

        let px = f32x4(pts[i].x as f32, pts[i + 1].x as f32, pts[i + 2].x as f32, pts[i + 3].x as f32);
        let py = f32x4(pts[i].y as f32, pts[i + 1].y as f32, pts[i + 2].y as f32, pts[i + 3].y as f32);
        let dx = f32x4_sub(qx, px);
        let dy = f32x4_sub(qy, py);
        let d2 = f32x4_relaxed_madd(dx, dx, f32x4_mul(dy, dy));

        let arr = [
            f32x4_extract_lane::<0>(d2) as f64,
            f32x4_extract_lane::<1>(d2) as f64,
            f32x4_extract_lane::<2>(d2) as f64,
            f32x4_extract_lane::<3>(d2) as f64,
        ];
        for lane in 0..4 {
            if arr[lane] >= max_dist_sq {
                max_dist_sq = arr[lane];
                split_idx = i + lane;
            }
        }
        i += 4;
    }

    while i < n - 1 {
        let q = bez.eval(u[i]);
        let d2 = (q - pts[i]).length_squared();
        if d2 >= max_dist_sq {
            max_dist_sq = d2;
            split_idx = i;
        }
        i += 1;
    }

    (max_dist_sq, split_idx)
}

#[inline]
fn newton_raphson_root_find(bez: &CubicBezier, p: DVec2, u: f64) -> f64 {
    let q0 = bez.eval(u);
    let q1 = bez.deriv1(u);
    let q2 = bez.deriv2(u);
    let diff = q0 - p;
    let num = diff.dot(q1);
    let den = q1.length_squared() + diff.dot(q2);
    if den.abs() < 1e-14 {
        return u;
    }
    (u - num / den).clamp(0.0, 1.0)
}

fn reparameterize(pts: &[DVec2], u: &mut [f64], bez: &CubicBezier) {
    for i in 1..(pts.len() - 1) {
        u[i] = newton_raphson_root_find(bez, pts[i], u[i]);
    }
}

fn fit_cubic_recursive(
    pts: &[DVec2],
    t_hat1: DVec2,
    t_hat2: DVec2,
    err_tol_sq: f64,
    out: &mut SmallVec<[CubicBezier; 64]>,
) {
    let n = pts.len();
    if n <= 2 {
        let p0 = pts[0];
        let p3 = pts[n - 1];
        let dist = (p3 - p0).length() / 3.0;
        out.push(CubicBezier {
            p0,
            p1: p0 + t_hat1 * dist,
            p2: p3 + t_hat2 * dist,
            p3,
        });
        return;
    }

    let mut u = chord_length_parameterize(pts);
    let mut bez = generate_bezier(pts, &u, t_hat1, t_hat2);
    let (mut max_err, mut split_idx) = compute_max_error_relaxed(pts, &bez, &u);

    if max_err < err_tol_sq {
        out.push(bez);
        return;
    }

    if max_err < err_tol_sq * 4.0 {
        for _ in 0..4 {
            reparameterize(pts, &mut u, &bez);
            bez = generate_bezier(pts, &u, t_hat1, t_hat2);
            let (err, idx) = compute_max_error_relaxed(pts, &bez, &u);
            max_err = err;
            split_idx = idx;
            if max_err < err_tol_sq {
                out.push(bez);
                return;
            }
        }
    }

    let split = split_idx.clamp(1, n - 2);
    let t_center = center_tangent(pts, split);
    fit_cubic_recursive(&pts[..=split], t_hat1, t_center, err_tol_sq, out);
    fit_cubic_recursive(&pts[split..], -t_center, t_hat2, err_tol_sq, out);
}

pub fn fit_cubic_beziers(pts: &[DVec2], error_tol: f64) -> SmallVec<[CubicBezier; 64]> {
    let mut out = SmallVec::new();
    if pts.len() < 2 {
        return out;
    }
    let t_hat1 = left_tangent(pts, 0);
    let t_hat2 = right_tangent(pts, pts.len() - 1);
    fit_cubic_recursive(pts, t_hat1, t_hat2, error_tol * error_tol, &mut out);
    out
}

pub fn bezier_arc_length_and_quant(beziers: &[CubicBezier]) -> (f64, i32) {
    let mut total_len = 0.0f64;
    let mut acc = f32x4_splat(0.0);
    let steps = 8usize;
    let dt = 1.0 / (steps as f64);

    for b in beziers {
        let mut prev = b.p0;
        for s in 1..=steps {
            let cur = b.eval((s as f64) * dt);
            let seg = (cur - prev).length();
            total_len += seg;
            let v = f32x4(cur.x as f32, cur.y as f32, seg as f32, 1.0);
            acc = f32x4_relaxed_madd(v, f32x4_splat(0.25), acc);
            prev = cur;
        }
    }
    let q = i32x4_relaxed_trunc_f32x4(f32x4_relaxed_min(
        f32x4_relaxed_max(acc, f32x4_splat(-1e6)),
        f32x4_splat(1e6),
    ));
    let sum = i32x4_extract_lane::<0>(q)
        .wrapping_add(i32x4_extract_lane::<1>(q))
        .wrapping_add(i32x4_extract_lane::<2>(q))
        .wrapping_add(i32x4_extract_lane::<3>(q));
    (total_len, sum)
}
