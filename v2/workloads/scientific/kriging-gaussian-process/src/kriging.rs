use core::arch::wasm32::*;
use nalgebra::{DMatrix, DVector};

use crate::variogram::VariogramModel;

pub struct KrigingSystem {
    pub n: usize,
    pub xs: Vec<f64>,
    pub ys: Vec<f64>,
    pub model: VariogramModel,
    pub c0: f64,
    pub gp_mean: f64,
    // Dual Ordinary Kriging weights: K_ok * [alpha_ok; mu_trend] = [z; 0]
    pub ok_dual_weights: DVector<f64>,
    pub ok_inv: DMatrix<f64>,
    // Dense Cholesky factor of pure SPD GP covariance matrix C
    pub gp_chol_alpha: DVector<f64>,
    pub c_mat: DMatrix<f64>,
}

impl KrigingSystem {
    pub fn build(xs: Vec<f64>, ys: Vec<f64>, zs: Vec<f64>, model: VariogramModel) -> Option<Self> {
        let n = xs.len();
        let c0 = model.covariance(0.0);

        let mut c_mat = DMatrix::<f64>::zeros(n, n);
        let mut k_ok = DMatrix::<f64>::zeros(n + 1, n + 1);

        for i in 0..n {
            c_mat[(i, i)] = c0 + 1e-8;
            k_ok[(i, i)] = c0 + 1e-8;
            k_ok[(i, n)] = 1.0;
            k_ok[(n, i)] = 1.0;
            for j in (i + 1)..n {
                let dx = xs[i] - xs[j];
                let dy = ys[i] - ys[j];
                let h = libm::sqrt(dx * dx + dy * dy);
                let cov = model.covariance(h);
                c_mat[(i, j)] = cov;
                c_mat[(j, i)] = cov;
                k_ok[(i, j)] = cov;
                k_ok[(j, i)] = cov;
            }
        }
        k_ok[(n, n)] = 0.0;

        // Pure SPD Cholesky factorization for GP prior & generalized least squares mean
        let chol = c_mat.clone().cholesky()?;
        let ones = DVector::<f64>::from_element(n, 1.0);
        let z_vec = DVector::<f64>::from_column_slice(&zs);
        let c_inv_1 = chol.solve(&ones);
        let c_inv_z = chol.solve(&z_vec);
        let gp_mean = ones.dot(&c_inv_z) / ones.dot(&c_inv_1);
        let residual = &z_vec - &ones * gp_mean;
        let gp_chol_alpha = chol.solve(&residual);

        // Ordinary Kriging LU inverse for exact point predictions and kriging variances
        let lu = k_ok.lu();
        let mut rhs = DVector::<f64>::zeros(n + 1);
        for i in 0..n {
            rhs[i] = zs[i];
        }
        let ok_dual_weights = lu.solve(&rhs)?;
        let ok_inv = lu.try_inverse()?;

        Some(Self {
            n,
            xs,
            ys,
            model,
            c0,
            gp_mean,
            ok_dual_weights,
            ok_inv,
            gp_chol_alpha,
            c_mat,
        })
    }

    /// Evaluate covariance vector c(x_*) using SIMD128 distance computation.
    fn eval_cov_vec(&self, x: f64, y: f64, out: &mut [f64]) {
        let vx = f64x2_splat(x);
        let vy = f64x2_splat(y);
        let mut i = 0;
        while i + 1 < self.n {
            let xi = unsafe { v128_load(self.xs.as_ptr().add(i) as *const v128) };
            let yi = unsafe { v128_load(self.ys.as_ptr().add(i) as *const v128) };
            let dx = f64x2_sub(vx, xi);
            let dy = f64x2_sub(vy, yi);
            let h = f64x2_sqrt(f64x2_add(f64x2_mul(dx, dx), f64x2_mul(dy, dy)));
            out[i] = self.model.covariance(f64x2_extract_lane::<0>(h));
            out[i + 1] = self.model.covariance(f64x2_extract_lane::<1>(h));
            i += 2;
        }
        while i < self.n {
            let dx = x - self.xs[i];
            let dy = y - self.ys[i];
            out[i] = self.model.covariance(libm::sqrt(dx * dx + dy * dy));
            i += 1;
        }
    }

    /// Returns (ordinary_kriging_pred, ordinary_kriging_var, gp_cholesky_pred).
    pub fn predict(&self, x: f64, y: f64, cov_buf: &mut [f64]) -> (f64, f64, f64) {
        self.eval_cov_vec(x, y, &mut cov_buf[..self.n]);
        cov_buf[self.n] = 1.0;

        // Dual Ordinary Kriging prediction: z_hat = sum_{i=0..n-1} alpha_i * c_i + mu_ok * 1
        let mut ok_pred = self.ok_dual_weights[self.n];
        let mut gp_pred = self.gp_mean;
        for i in 0..self.n {
            ok_pred += self.ok_dual_weights[i] * cov_buf[i];
            gp_pred += self.gp_chol_alpha[i] * cov_buf[i];
        }

        // Exact kriging variance: sigma_OK^2 = c0 - [c; 1]^T K_ok^{-1} [c; 1]
        let mut quad = 0.0;
        for i in 0..=self.n {
            let mut row_dot = 0.0;
            for j in 0..=self.n {
                row_dot += self.ok_inv[(i, j)] * cov_buf[j];
            }
            quad += cov_buf[i] * row_dot;
        }
        let ok_var = (self.c0 - quad).max(0.0);
        (ok_pred, ok_var, gp_pred)
    }

    /// Leave-One-Out Cross Validation RMSE & MSSE via exact Cholesky LOO shortcut:
    /// For residual e_i = alpha_i / (C^{-1})_{ii}, var_i = 1 / (C^{-1})_{ii}.
    pub fn loocv_metrics(&self) -> Option<(f64, f64)> {
        let chol = self.c_mat.clone().cholesky()?;
        let c_inv = chol.inverse();
        let mut sum_sq = 0.0;
        let mut sum_std_sq = 0.0;
        for i in 0..self.n {
            let d = c_inv[(i, i)];
            if d <= 1e-14 {
                return None;
            }
            let err_i = self.gp_chol_alpha[i] / d;
            let var_i = 1.0 / d;
            sum_sq += err_i * err_i;
            sum_std_sq += (err_i * err_i) / var_i;
        }
        let n_f = self.n as f64;
        Some((libm::sqrt(sum_sq / n_f), sum_std_sq / n_f))
    }
}
