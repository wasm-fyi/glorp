use libm::{exp, log, log10, sqrt};
use nalgebra::{DMatrix, DVector};

extern "C" {
    fn ihcp_residual_norm_hinted(r_ptr: *const f64, m: i32, cap_sq: f64) -> f64;
}

pub struct SvdCache {
    pub s: DVector<f64>,
    pub vt: DMatrix<f64>,
    pub uty: DVector<f64>,
    pub m: usize,
    pub n: usize,
}

impl SvdCache {
    pub fn from_system(a: &DMatrix<f64>, y: &DVector<f64>) -> Self {
        let svd = a.clone().svd(true, true);
        let u = svd.u.expect("SVD U");
        let vt = svd.v_t.expect("SVD Vt");
        let s = svd.singular_values;
        let uty = u.transpose() * y;
        Self {
            s,
            vt,
            uty,
            m: a.nrows(),
            n: a.ncols(),
        }
    }

    pub fn condition_number(&self) -> f64 {
        let s_max = self.s[0];
        let s_min = self.s[self.s.len() - 1].max(1e-18);
        s_max / s_min
    }

    /// Evaluates SVD-Tikhonov solution q_lambda and (residual_norm, sol_norm, gcv_score).
    pub fn eval_svd_tikhonov(&self, lambda: f64, a: &DMatrix<f64>, y: &DVector<f64>) -> (DVector<f64>, f64, f64, f64) {
        let lam2 = lambda * lambda;
        let k = self.s.len();
        let mut coeffs = DVector::<f64>::zeros(self.n);
        let mut df_trace = 0.0;
        for i in 0..k {
            let si = self.s[i];
            let s2 = si * si;
            let gamma = s2 / (s2 + lam2);
            df_trace += gamma;
            coeffs[i] = (si / (s2 + lam2)) * self.uty[i];
        }
        let q = self.vt.transpose() * coeffs;
        let r = a * &q - y;
        let res_sq = unsafe { ihcp_residual_norm_hinted(r.as_ptr(), r.len() as i32, 1e30) };
        let res_norm = sqrt(res_sq);
        let sol_norm = q.norm();
        let denom = (self.m as f64) - df_trace;
        let gcv = if denom > 1e-9 { res_sq / (denom * denom) } else { 1e30 };
        (q, res_norm, sol_norm, gcv)
    }
}

/// Builds the 2nd-order discrete smoothing operator L2 ((N-2) x N).
pub fn build_second_diff_op(n: usize) -> DMatrix<f64> {
    let mut l2 = DMatrix::<f64>::zeros(n - 2, n);
    for i in 0..(n - 2) {
        l2[(i, i)] = 1.0;
        l2[(i, i + 1)] = -2.0;
        l2[(i, i + 2)] = 1.0;
    }
    l2
}

/// Solves 2nd-order Tikhonov least-squares: min ||[A; lam*L2] q - [y; 0]||_2 via QR.
pub fn solve_l2_tikhonov(
    a: &DMatrix<f64>,
    y: &DVector<f64>,
    l2: &DMatrix<f64>,
    lambda: f64,
) -> (DVector<f64>, f64, f64) {
    let m = a.nrows();
    let n = a.ncols();
    let p = l2.nrows();
    let mut stacked = DMatrix::<f64>::zeros(m + p, n);
    stacked.view_mut((0, 0), (m, n)).copy_from(a);
    let scaled_l2 = l2 * lambda;
    stacked.view_mut((m, 0), (p, n)).copy_from(&scaled_l2);

    let mut rhs = DVector::<f64>::zeros(m + p);
    rhs.rows_mut(0, m).copy_from(y);

    let qr = stacked.qr();
    let q_mat = qr.q();
    let r_mat = qr.r();
    let qty = q_mat.transpose() * rhs;
    let q = r_mat
        .view((0, 0), (n, n))
        .solve_upper_triangular(&qty.rows(0, n))
        .unwrap_or_else(|| DVector::<f64>::zeros(n));

    let r = a * &q - y;
    let res_norm = sqrt(unsafe { ihcp_residual_norm_hinted(r.as_ptr(), r.len() as i32, 1e30) });
    let reg_norm = (l2 * &q).norm();
    (q, res_norm, reg_norm)
}

pub struct SelectionResult {
    pub lambda_lcurve: f64,
    pub max_curvature: f64,
    pub q_lcurve: DVector<f64>,
    pub lambda_morozov: f64,
    pub q_morozov: DVector<f64>,
    pub lambda_gcv: f64,
    pub q_gcv: DVector<f64>,
}

/// Selects optimal regularization parameter via L-curve maximum curvature,
/// Morozov's discrepancy principle, and Generalized Cross-Validation.
pub fn select_regularization(a: &DMatrix<f64>, y: &DVector<f64>, delta_noise: f64) -> (SvdCache, SelectionResult) {
    let svd = SvdCache::from_system(a, y);
    let l2 = build_second_diff_op(svd.n);

    // 1. Sample 32 log-spaced lambdas relative to sigma_max for L-curve and GCV
    const N_GRID: usize = 32;
    let s_max = svd.s[0].max(1e-12);
    let log_min = -5.5f64;
    let log_max = -0.3f64;
    let mut xi = [0.0f64; N_GRID];
    let mut eta = [0.0f64; N_GRID];
    let mut lams = [0.0f64; N_GRID];

    let mut best_gcv_score = 1e30;
    let mut best_gcv_lam = s_max * 1e-2;
    let mut best_gcv_q = DVector::<f64>::zeros(svd.n);

    for k in 0..N_GRID {
        let t = (k as f64) / ((N_GRID - 1) as f64);
        let lam = s_max * exp(log(10.0) * (log_min + t * (log_max - log_min)));
        lams[k] = lam;

        let (_, res_l2, reg_l2) = solve_l2_tikhonov(a, y, &l2, lam);
        xi[k] = log10(res_l2.max(1e-12));
        eta[k] = log10(reg_l2.max(1e-12));

        let (q_svd, _, _, gcv) = svd.eval_svd_tikhonov(lam, a, y);
        if gcv < best_gcv_score {
            best_gcv_score = gcv;
            best_gcv_lam = lam;
            best_gcv_q = q_svd;
        }
    }

    // Menger discrete curvature along L-curve (xi_k, eta_k)
    let mut best_curv = -1e30;
    let mut best_idx = 1usize;
    for k in 1..(N_GRID - 1) {
        let dx1 = xi[k] - xi[k - 1];
        let dy1 = eta[k] - eta[k - 1];
        let dx2 = xi[k + 1] - xi[k];
        let dy2 = eta[k + 1] - eta[k];
        let dx = xi[k + 1] - xi[k - 1];
        let dy = eta[k + 1] - eta[k - 1];
        let cross = dx1 * dy2 - dy1 * dx2;
        let len1 = sqrt(dx1 * dx1 + dy1 * dy1).max(1e-9);
        let len2 = sqrt(dx2 * dx2 + dy2 * dy2).max(1e-9);
        let len3 = sqrt(dx * dx + dy * dy).max(1e-9);
        let kappa = 2.0 * cross / (len1 * len2 * len3);
        if kappa > best_curv {
            best_curv = kappa;
            best_idx = k;
        }
    }

    let lam_lcurve = lams[best_idx];
    let (q_lcurve, _, _) = solve_l2_tikhonov(a, y, &l2, lam_lcurve);

    // 2. Morozov discrepancy principle: ||A q_lam - y||_2 = 1.05 * delta_noise
    let target = 1.05 * delta_noise;
    let mut lo = -6.5f64;
    let mut hi = 0.2f64;
    for _ in 0..28 {
        let mid = 0.5 * (lo + hi);
        let lam = s_max * exp(log(10.0) * mid);
        let (_, res, _) = solve_l2_tikhonov(a, y, &l2, lam);
        if res < target {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    let lam_morozov = s_max * exp(log(10.0) * 0.5 * (lo + hi));
    let (q_morozov, _, _) = solve_l2_tikhonov(a, y, &l2, lam_morozov);

    (
        svd,
        SelectionResult {
            lambda_lcurve: lam_lcurve,
            max_curvature: best_curv,
            q_lcurve,
            lambda_morozov: lam_morozov,
            q_morozov,
            lambda_gcv: best_gcv_lam,
            q_gcv: best_gcv_q,
        },
    )
}
