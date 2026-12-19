use core::arch::wasm32::*;
use glam::Vec2;
use xxhash_rust::xxh3::xxh3_64;

#[derive(Clone, Copy)]
pub struct CubicBezier {
    pub p0: Vec2,
    pub p1: Vec2,
    pub p2: Vec2,
    pub p3: Vec2,
}

#[derive(Clone, Copy)]
pub struct CircularArc {
    pub start: Vec2,
    pub end: Vec2,
    pub center: Vec2,
    pub radius: f32,
    pub start_angle: f32,
    pub sweep_angle: f32,
    pub is_line: bool,
}

impl CircularArc {
    pub fn from_points_tangent(a: Vec2, b: Vec2, t_a: Vec2) -> Self {
        let ab = b - a;
        let len2 = ab.length_squared();
        let n = Vec2::new(-t_a.y, t_a.x);
        let denom = 2.0 * ab.dot(n);
        if libm::fabsf(denom) < 1e-5 * len2.max(1.0) || len2 < 1e-8 {
            return Self {
                start: a,
                end: b,
                center: (a + b) * 0.5,
                radius: 0.0,
                start_angle: 0.0,
                sweep_angle: 0.0,
                is_line: true,
            };
        }
        let signed_r = len2 / denom;
        let center = a + n * signed_r;
        let radius = libm::fabsf(signed_r);
        let va = a - center;
        let vb = b - center;
        let start_angle = libm::atan2f(va.y, va.x);
        let end_angle = libm::atan2f(vb.y, vb.x);
        let mut sweep = end_angle - start_angle;
        let pi = core::f32::consts::PI;
        if signed_r > 0.0 {
            while sweep < 0.0 {
                sweep += 2.0 * pi;
            }
            while sweep > 2.0 * pi {
                sweep -= 2.0 * pi;
            }
        } else {
            while sweep > 0.0 {
                sweep -= 2.0 * pi;
            }
            while sweep < -2.0 * pi {
                sweep += 2.0 * pi;
            }
        }
        Self {
            start: a,
            end: b,
            center,
            radius,
            start_angle,
            sweep_angle: sweep,
            is_line: false,
        }
    }

    #[inline]
    pub fn arc_length(&self) -> f32 {
        if self.is_line {
            (self.end - self.start).length()
        } else {
            self.radius * libm::fabsf(self.sweep_angle)
        }
    }

    #[inline]
    pub fn point_at(&self, u: f32) -> Vec2 {
        if self.is_line {
            self.start.lerp(self.end, u)
        } else {
            let ang = self.start_angle + self.sweep_angle * u;
            self.center + Vec2::new(libm::cosf(ang), libm::sinf(ang)) * self.radius
        }
    }

    /// Distance from point p to circular arc segment
    pub fn distance_to_point(&self, p: Vec2) -> f32 {
        if self.is_line {
            let ab = self.end - self.start;
            let len2 = ab.length_squared();
            if len2 < 1e-10 {
                return (p - self.start).length();
            }
            let t = ((p - self.start).dot(ab) / len2).clamp(0.0, 1.0);
            return (p - (self.start + ab * t)).length();
        }
        let vp = p - self.center;
        let ang = libm::atan2f(vp.y, vp.x);
        let pi = core::f32::consts::PI;
        let mut diff = ang - self.start_angle;
        if self.sweep_angle >= 0.0 {
            while diff < 0.0 {
                diff += 2.0 * pi;
            }
            if diff <= self.sweep_angle {
                return libm::fabsf(vp.length() - self.radius);
            }
        } else {
            while diff > 0.0 {
                diff -= 2.0 * pi;
            }
            if diff >= self.sweep_angle {
                return libm::fabsf(vp.length() - self.radius);
            }
        }
        (p - self.start).length().min((p - self.end).length())
    }
}

impl CubicBezier {
    #[inline]
    pub fn eval(&self, t: f32) -> Vec2 {
        let u = 1.0 - t;
        let u2 = u * u;
        let t2 = t * t;
        self.p0 * (u2 * u)
            + self.p1 * (3.0 * u2 * t)
            + self.p2 * (3.0 * u * t2)
            + self.p3 * (t2 * t)
    }

    #[inline]
    pub fn deriv(&self, t: f32) -> Vec2 {
        let u = 1.0 - t;
        (self.p1 - self.p0) * (3.0 * u * u)
            + (self.p2 - self.p1) * (6.0 * u * t)
            + (self.p3 - self.p2) * (3.0 * t * t)
    }

    pub fn split(&self, t: f32) -> (CubicBezier, CubicBezier) {
        let p01 = self.p0.lerp(self.p1, t);
        let p12 = self.p1.lerp(self.p2, t);
        let p23 = self.p2.lerp(self.p3, t);
        let p012 = p01.lerp(p12, t);
        let p123 = p12.lerp(p23, t);
        let p0123 = p012.lerp(p123, t);
        (
            CubicBezier {
                p0: self.p0,
                p1: p01,
                p2: p012,
                p3: p0123,
            },
            CubicBezier {
                p0: p0123,
                p1: p123,
                p2: p23,
                p3: self.p3,
            },
        )
    }

    /// Find inflection parameters t in (0.001, 0.999) where B'(t) x B''(t) == 0
    pub fn inflections(&self) -> ([f32; 2], usize) {
        let a = self.p1 - self.p0;
        let b = self.p2 - self.p1 * 2.0 + self.p0;
        let c = self.p3 - self.p2 * 3.0 + self.p1 * 3.0 - self.p0;

        let cross = |u: Vec2, v: Vec2| u.x * v.y - u.y * v.x;
        let c2 = cross(b, c);
        let c1 = cross(a, c);
        let c0 = cross(a, b);

        let mut out = [0.0f32; 2];
        let mut count = 0usize;

        if libm::fabsf(c2) < 1e-7 {
            if libm::fabsf(c1) > 1e-7 {
                let t = -c0 / c1;
                if t > 0.005 && t < 0.995 {
                    out[count] = t;
                    count += 1;
                }
            }
        } else {
            let disc = c1 * c1 - 4.0 * c2 * c0;
            if disc >= 0.0 {
                let sq = libm::sqrtf(disc);
                let t1 = (-c1 - sq) / (2.0 * c2);
                let t2 = (-c1 + sq) / (2.0 * c2);
                let mut cand = [t1, t2];
                if cand[0] > cand[1] {
                    cand.swap(0, 1);
                }
                for t in cand {
                    if t > 0.005 && t < 0.995 && (count == 0 || libm::fabsf(t - out[0]) > 1e-3) {
                        out[count] = t;
                        count += 1;
                    }
                }
            }
        }
        (out, count)
    }
}

fn endpoint_tangent(c: &CubicBezier, at_start: bool) -> Vec2 {
    if at_start {
        let d0 = c.p1 - c.p0;
        if d0.length_squared() > 1e-8 {
            return d0.normalize();
        }
        let d1 = c.p2 - c.p0;
        if d1.length_squared() > 1e-8 {
            return d1.normalize();
        }
        (c.p3 - c.p0).normalize_or_zero()
    } else {
        let d0 = c.p3 - c.p2;
        if d0.length_squared() > 1e-8 {
            return d0.normalize();
        }
        let d1 = c.p3 - c.p1;
        if d1.length_squared() > 1e-8 {
            return d1.normalize();
        }
        (c.p3 - c.p0).normalize_or_zero()
    }
}

/// Construct G1-continuous incenter biarc pair for an inflection-free cubic segment
fn build_biarc_pair(c: &CubicBezier) -> (CircularArc, CircularArc) {
    let t0 = endpoint_tangent(c, true);
    let t1 = endpoint_tangent(c, false);
    let v = c.p3 - c.p0;
    let v_len2 = v.length_squared();
    if v_len2 < 1e-8 {
        let arc = CircularArc::from_points_tangent(c.p0, c.p3, t0);
        return (arc, arc);
    }

    let t_sum = t0 + t1;
    let denom = 2.0 * (1.0 - t0.dot(t1));
    let d = if libm::fabsf(denom) < 1e-5 {
        let vt0 = v.dot(t0);
        if libm::fabsf(vt0) > 1e-5 {
            v_len2 / (4.0 * vt0)
        } else {
            0.25 * libm::sqrtf(v_len2)
        }
    } else {
        let vt = v.dot(t_sum);
        let disc = (vt * vt + denom * v_len2).max(0.0);
        (libm::sqrtf(disc) - vt) / denom
    };

    let q0 = c.p0 + t0 * d;
    let q1 = c.p3 - t1 * d;
    let join = (q0 + q1) * 0.5;

    let arc1 = CircularArc::from_points_tangent(c.p0, join, t0);
    let arc2 = CircularArc::from_points_tangent(join, c.p3, (q1 - join).normalize_or(t1));
    // Note: at join, arc2 tangent matches q1->p3? Wait: arc2 goes from join to p3 with end tangent t1.
    // Let's construct arc2 from p3 backwards with -t1 so G1 at p3 is exact, or from join with tangent at join:
    // For equal-d incenter biarc, the tangent at join is parallel to (q1 - q0) when d1==d2?
    // Actually arc2 from p3 to join with tangent -t1 has identical circle to join->p3 with end tangent t1!
    let mut arc2_rev = CircularArc::from_points_tangent(c.p3, join, -t1);
    arc2_rev.start = join;
    arc2_rev.end = c.p3;
    arc2_rev.start_angle += arc2_rev.sweep_angle;
    arc2_rev.sweep_angle = -arc2_rev.sweep_angle;
    let _ = arc2;
    (arc1, arc2_rev)
}

/// SIMD128-accelerated Hausdorff bound between cubic curve and biarc pair
fn hausdorff_error_simd(c: &CubicBezier, a1: &CircularArc, a2: &CircularArc) -> f32 {
    let mut max_err = 0.0f32;
    let ts_base = f32x4(1.0 / 16.0, 2.0 / 16.0, 3.0 / 16.0, 4.0 / 16.0);
    let step = f32x4_splat(4.0 / 16.0);
    let ones = f32x4_splat(1.0);
    let threes = f32x4_splat(3.0);

    let p0x = f32x4_splat(c.p0.x);
    let p0y = f32x4_splat(c.p0.y);
    let p1x = f32x4_splat(c.p1.x);
    let p1y = f32x4_splat(c.p1.y);
    let p2x = f32x4_splat(c.p2.x);
    let p2y = f32x4_splat(c.p2.y);
    let p3x = f32x4_splat(c.p3.x);
    let p3y = f32x4_splat(c.p3.y);

    let mut ts = ts_base;
    for _ in 0..4 {
        let us = f32x4_sub(ones, ts);
        let u2 = f32x4_mul(us, us);
        let t2 = f32x4_mul(ts, ts);
        let b0 = f32x4_mul(u2, us);
        let b1 = f32x4_mul(threes, f32x4_mul(u2, ts));
        let b2 = f32x4_mul(threes, f32x4_mul(us, t2));
        let b3 = f32x4_mul(t2, ts);

        let xs = f32x4_add(
            f32x4_add(f32x4_mul(p0x, b0), f32x4_mul(p1x, b1)),
            f32x4_add(f32x4_mul(p2x, b2), f32x4_mul(p3x, b3)),
        );
        let ys = f32x4_add(
            f32x4_add(f32x4_mul(p0y, b0), f32x4_mul(p1y, b1)),
            f32x4_add(f32x4_mul(p2y, b2), f32x4_mul(p3y, b3)),
        );

        let px = [
            f32x4_extract_lane::<0>(xs),
            f32x4_extract_lane::<1>(xs),
            f32x4_extract_lane::<2>(xs),
            f32x4_extract_lane::<3>(xs),
        ];
        let py = [
            f32x4_extract_lane::<0>(ys),
            f32x4_extract_lane::<1>(ys),
            f32x4_extract_lane::<2>(ys),
            f32x4_extract_lane::<3>(ys),
        ];

        for lane in 0..4 {
            let pt = Vec2::new(px[lane], py[lane]);
            let d = a1.distance_to_point(pt).min(a2.distance_to_point(pt));
            if d > max_err {
                max_err = d;
            }
        }
        ts = f32x4_add(ts, step);
    }
    max_err
}

fn fit_recursive(c: &CubicBezier, tol: f32, depth: u32, out: &mut Vec<CircularArc>, max_err_acc: &mut f32) {
    let (a1, a2) = build_biarc_pair(c);
    let err = hausdorff_error_simd(c, &a1, &a2);
    if err <= tol || depth >= 5 || out.len() + 2 >= 256 {
        if err > *max_err_acc {
            *max_err_acc = err;
        }
        out.push(a1);
        out.push(a2);
        return;
    }
    let (left, right) = c.split(0.5);
    fit_recursive(&left, tol, depth + 1, out, max_err_acc);
    fit_recursive(&right, tol, depth + 1, out, max_err_acc);
}

pub fn fit_cubic_to_biarcs(c: &CubicBezier, tol: f32, out: &mut Vec<CircularArc>) -> f32 {
    out.clear();
    let (infs, n_inf) = c.inflections();
    let mut segs = [CubicBezier {
        p0: Vec2::ZERO,
        p1: Vec2::ZERO,
        p2: Vec2::ZERO,
        p3: Vec2::ZERO,
    }; 3];
    let n_segs;
    if n_inf == 0 {
        segs[0] = *c;
        n_segs = 1;
    } else if n_inf == 1 {
        let (s0, s1) = c.split(infs[0]);
        segs[0] = s0;
        segs[1] = s1;
        n_segs = 2;
    } else {
        let (s0, rem) = c.split(infs[0]);
        let t2_adj = ((infs[1] - infs[0]) / (1.0 - infs[0])).clamp(0.01, 0.99);
        let (s1, s2) = rem.split(t2_adj);
        segs[0] = s0;
        segs[1] = s1;
        segs[2] = s2;
        n_segs = 3;
    }

    let mut max_err = 0.0f32;
    for i in 0..n_segs {
        fit_recursive(&segs[i], tol, 0, out, &mut max_err);
    }
    max_err
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut arcs: Vec<CircularArc> = Vec::with_capacity(256);
    let mut buf = [0u8; 64];
    let mut h: u64 = 14695981039346656037;

    for idx in 0..40u32 {
        let f = idx as f32;
        let phase = f * 0.43;
        let c = CubicBezier {
            p0: Vec2::new(10.0 + 4.0 * libm::sinf(phase), 12.0 + 3.0 * libm::cosf(phase)),
            p1: Vec2::new(45.0 + 35.0 * libm::cosf(phase * 1.3), 110.0 - 45.0 * libm::sinf(phase * 0.7)),
            p2: Vec2::new(85.0 - 30.0 * libm::sinf(phase * 1.7), -25.0 + 60.0 * libm::cosf(phase * 1.1)),
            p3: Vec2::new(130.0 + 10.0 * libm::cosf(phase * 0.5), 75.0 + 25.0 * libm::sinf(phase * 1.5)),
        };

        let max_err = fit_cubic_to_biarcs(&c, 0.08, &mut arcs);
        let mut total_len = 0.0f32;
        for a in &arcs {
            total_len += a.arc_length();
            let mid = a.point_at(0.5);
            let qx = i32x4_trunc_sat_f32x4(f32x4(mid.x * 16.0, mid.y * 16.0, a.radius * 8.0, a.sweep_angle * 1024.0));
            let m0 = i32x4_extract_lane::<0>(qx) as u32;
            let m1 = i32x4_extract_lane::<1>(qx) as u32;
            let m2 = i32x4_extract_lane::<2>(qx) as u32;
            let m3 = i32x4_extract_lane::<3>(qx) as u32;
            h = (h ^ ((m0 as u64) | ((m1 as u64) << 32))) * 1099511628211;
            h = (h ^ ((m2 as u64) | ((m3 as u64) << 32))) * 1099511628211;
        }

        // Evaluate 16x16 SDF grid over the fitted biarc chain
        let mut sdf_sum = 0i32;
        for gy in 0..16 {
            for gx in 0..16 {
                let pt = Vec2::new(gx as f32 * 9.0, gy as f32 * 7.0 - 10.0);
                let mut best_d = 1e9f32;
                for a in &arcs {
                    let d = a.distance_to_point(pt);
                    if d < best_d {
                        best_d = d;
                    }
                }
                sdf_sum = sdf_sum.wrapping_add((best_d * 16.0) as i32);
            }
        }

        buf[0..4].copy_from_slice(&(arcs.len() as u32).to_le_bytes());
        buf[4..8].copy_from_slice(&((total_len * 100.0) as i32).to_le_bytes());
        buf[8..12].copy_from_slice(&((max_err * 10000.0) as i32).to_le_bytes());
        buf[12..16].copy_from_slice(&sdf_sum.to_le_bytes());
        h ^= xxh3_64(&buf[0..16]);
        h = h.wrapping_mul(1099511628211);
    }

    h
}
