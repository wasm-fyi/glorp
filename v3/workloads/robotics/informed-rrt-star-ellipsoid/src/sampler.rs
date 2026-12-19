use nalgebra::{DMatrix, DVector};
use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

pub struct ProlateEllipsoidSampler {
    pub dim: usize,
    pub x_center: DVector<f64>,
    pub rotation: DMatrix<f64>,
    pub c_min: f64,
    pub rng: ChaCha8Rng,
}

impl ProlateEllipsoidSampler {
    pub fn new(start: &DVector<f64>, goal: &DVector<f64>, seed: u64) -> Self {
        let dim = start.len();
        let diff = goal - start;
        let c_min = diff.norm().max(1e-9);
        let x_center = (start + goal) * 0.5;

        // Wahba / SVD rotation aligning e_1 = [1, 0, ..., 0]^T with a_1 = (goal - start) / c_min
        let a1 = &diff / c_min;
        let mut m_mat = DMatrix::<f64>::zeros(dim, dim);
        for i in 0..dim {
            m_mat[(i, 0)] = a1[i];
        }
        let svd = m_mat.svd(true, true);
        let rotation = match (svd.u, svd.v_t) {
            (Some(mut u), Some(vt)) => {
                let mut det_fix = DMatrix::<f64>::identity(dim, dim);
                let det = u.determinant() * vt.determinant();
                if det < 0.0 {
                    det_fix[(dim - 1, dim - 1)] = -1.0;
                }
                let r = &u * det_fix * &vt;
                // Ensure column 0 matches a1 (SVD sign consistency)
                if r.column(0).dot(&a1) < 0.0 {
                    u.column_mut(0).neg_mut();
                    let det2 = u.determinant() * vt.determinant();
                    let mut fix2 = DMatrix::<f64>::identity(dim, dim);
                    if det2 < 0.0 {
                        fix2[(dim - 1, dim - 1)] = -1.0;
                    }
                    u * fix2 * &vt
                } else {
                    r
                }
            }
            _ => DMatrix::identity(dim, dim),
        };

        Self {
            dim,
            x_center,
            rotation,
            c_min,
            rng: ChaCha8Rng::seed_from_u64(seed),
        }
    }

    #[inline]
    fn rand_u01(&mut self) -> f64 {
        ((self.rng.next_u64() >> 11) as f64) / ((1u64 << 53) as f64)
    }

    #[inline]
    fn rand_normal(&mut self) -> f64 {
        let u1 = (self.rand_u01()).max(1e-12);
        let u2 = self.rand_u01();
        libm::sqrt(-2.0 * libm::log(u1)) * libm::cos(6.283185307179586 * u2)
    }

    /// Sample uniformly inside the d-dimensional unit ball using Muller-Marsaglia method
    pub fn sample_unit_ball(&mut self) -> DVector<f64> {
        let mut g = DVector::<f64>::zeros(self.dim);
        let mut n2 = 0.0;
        for i in 0..self.dim {
            let v = self.rand_normal();
            g[i] = v;
            n2 += v * v;
        }
        let inv_n = 1.0 / libm::sqrt(n2.max(1e-24));
        let u = self.rand_u01().max(1e-12);
        let r = libm::pow(u, 1.0 / (self.dim as f64));
        g * (r * inv_n)
    }

    /// Gammell Informed RRT* prolate hyperspheroid sampler via explicit Cholesky factor L
    /// of the ellipsoid shape matrix Q_ell = C * diag(r_i^2) * C^T.
    pub fn sample_informed(&mut self, c_best: f64, lo: &[f64], hi: &[f64]) -> DVector<f64> {
        if !c_best.is_finite() || c_best <= self.c_min + 1e-9 {
            return self.sample_uniform(lo, hi);
        }

        let r1 = c_best * 0.5;
        let r_other = libm::sqrt((c_best * c_best - self.c_min * self.c_min).max(0.0)) * 0.5;

        // Build ellipsoid covariance matrix Sigma = C * diag(r1^2, r_other^2, ...) * C^T
        // and factor via Cholesky (Sigma = L * L^T) so x = L * u_ball + x_center
        let mut diag_sq = DMatrix::<f64>::zeros(self.dim, self.dim);
        diag_sq[(0, 0)] = r1 * r1;
        for i in 1..self.dim {
            diag_sq[(i, i)] = (r_other * r_other).max(1e-10);
        }
        let sigma = &self.rotation * diag_sq * self.rotation.transpose();
        let x_ball = self.sample_unit_ball();

        let x = if let Some(chol) = sigma.cholesky() {
            chol.l() * x_ball + &self.x_center
        } else {
            let mut scaled = x_ball;
            scaled[0] *= r1;
            for i in 1..self.dim {
                scaled[i] *= r_other;
            }
            &self.rotation * scaled + &self.x_center
        };

        // Clamp to workspace bounds
        let mut out = x;
        for i in 0..self.dim {
            out[i] = out[i].clamp(lo[i], hi[i]);
        }
        out
    }

    pub fn sample_uniform(&mut self, lo: &[f64], hi: &[f64]) -> DVector<f64> {
        let mut out = DVector::<f64>::zeros(self.dim);
        for i in 0..self.dim {
            out[i] = lo[i] + self.rand_u01() * (hi[i] - lo[i]);
        }
        out
    }
}
