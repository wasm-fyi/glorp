use crate::tableau::*;
use libm::{fabs, pow, sqrt};
use nalgebra::SVector;
use xxhash_rust::xxh64::Xxh64;

pub struct Rk45Stats {
    pub accepted: u32,
    pub rejected: u32,
    pub rhs_evals: u32,
    pub dense_samples: u32,
}

pub struct Rk45Result<const N: usize> {
    pub y_end: SVector<f64, N>,
    pub stats: Rk45Stats,
}

struct DensePoly<const N: usize> {
    t_old: f64,
    h_old: f64,
    r1: SVector<f64, N>,
    r2: SVector<f64, N>,
    r3: SVector<f64, N>,
    r4: SVector<f64, N>,
    r5: SVector<f64, N>,
}

impl<const N: usize> DensePoly<N> {
    fn eval(&self, t: f64) -> SVector<f64, N> {
        let theta = (t - self.t_old) / self.h_old;
        let theta1 = 1.0 - theta;
        self.r1
            + (self.r2 + (self.r3 + (self.r4 + self.r5 * theta1) * theta) * theta1) * theta
    }
}

#[inline]
fn hash_vec<const N: usize>(hasher: &mut Xxh64, v: &SVector<f64, N>) {
    for i in 0..N {
        let x = v[i];
        let scaled = x * 1e7;
        let q = if scaled >= 0.0 {
            (scaled + 0.5) as i64
        } else {
            (scaled - 0.5) as i64
        };
        hasher.update(&q.to_le_bytes());
    }
}

/// Adaptive Dormand-Prince RK5(4) integrator with FSAL, PI step-size controller,
/// and 4th-order continuous dense output sampling.
pub fn integrate_dopri5<const N: usize, F>(
    rhs: F,
    y0: SVector<f64, N>,
    t0: f64,
    t1: f64,
    h_init: f64,
    rtol: f64,
    atol: f64,
    sample_dt: f64,
    max_steps: u32,
    hasher: &mut Xxh64,
) -> Rk45Result<N>
where
    F: Fn(f64, &SVector<f64, N>) -> SVector<f64, N>,
{
    let mut t = t0;
    let mut y = y0;
    let mut h = fabs(h_init).min(fabs(t1 - t0));
    let mut k1 = rhs(t, &y);
    let mut stats = Rk45Stats {
        accepted: 0,
        rejected: 0,
        rhs_evals: 1,
        dense_samples: 0,
    };

    // PI controller parameters (Hairer-Norsett-Wanner DOPRI5)
    let beta = 0.04;
    let alpha = 0.2 - 0.75 * beta;
    let safety = 0.9;
    let mut fac_old = 1e-4;
    let mut last_rejected = false;
    let mut next_sample = t0 + sample_dt;

    for _ in 0..max_steps {
        if t >= t1 {
            break;
        }
        if t + h > t1 {
            h = t1 - t;
        }

        let k2 = rhs(t + C2 * h, &(y + k1 * (h * A21)));
        let k3 = rhs(t + C3 * h, &(y + (k1 * A31 + k2 * A32) * h));
        let k4 = rhs(t + C4 * h, &(y + (k1 * A41 + k2 * A42 + k3 * A43) * h));
        let k5 = rhs(
            t + C5 * h,
            &(y + (k1 * A51 + k2 * A52 + k3 * A53 + k4 * A54) * h),
        );
        let k6 = rhs(
            t + h,
            &(y + (k1 * A61 + k2 * A62 + k3 * A63 + k4 * A64 + k5 * A65) * h),
        );
        let y_next = y + (k1 * A71 + k3 * A73 + k4 * A74 + k5 * A75 + k6 * A76) * h;
        let k7 = rhs(t + h, &y_next);
        stats.rhs_evals += 6;

        let yerr = (k1 * E1 + k3 * E3 + k4 * E4 + k5 * E5 + k6 * E6 + k7 * E7) * h;
        let mut sq = 0.0;
        for i in 0..N {
            let sc = atol + rtol * fabs(y[i]).max(fabs(y_next[i]));
            let r = yerr[i] / sc;
            sq += r * r;
        }
        let err = sqrt(sq / (N as f64));

        if err <= 1.0 {
            // Accepted step: build dense output interpolant before advancing FSAL state
            let ydiff = y_next - y;
            let bspl = k1 * h - ydiff;
            let dense = DensePoly {
                t_old: t,
                h_old: h,
                r1: y,
                r2: ydiff,
                r3: bspl,
                r4: ydiff - k7 * h - bspl,
                r5: (k1 * D1 + k3 * D3 + k4 * D4 + k5 * D5 + k6 * D6 + k7 * D7) * h,
            };

            let t_new = t + h;
            while next_sample <= t_new + 1e-12 && next_sample <= t1 + 1e-12 {
                let ys = dense.eval(next_sample);
                hash_vec(hasher, &ys);
                stats.dense_samples += 1;
                next_sample += sample_dt;
            }

            // Advance FSAL: k7 becomes next k1 with zero extra RHS call
            t = t_new;
            y = y_next;
            k1 = k7;
            stats.accepted += 1;

            // PI step-size update
            let err_clamped = err.max(1e-10);
            let mut fac11 = pow(err_clamped, alpha);
            let fac = fac11 / pow(fac_old, beta);
            let mut scale = safety / fac;
            if scale < 0.2 {
                scale = 0.2;
            } else if scale > 5.0 {
                scale = 5.0;
            }
            if last_rejected && scale > 1.0 {
                scale = 1.0;
            }
            fac_old = err_clamped.max(1e-4);
            last_rejected = false;
            h *= scale;
        } else {
            // Step rejected: shrink h and retry from same (t, y, k1)
            let mut scale = safety / pow(err, alpha);
            if scale < 0.1 {
                scale = 0.1;
            } else if scale > 0.5 {
                scale = 0.5;
            }
            h *= scale;
            last_rejected = true;
            stats.rejected += 1;
        }
    }

    Rk45Result { y_end: y, stats }
}
