//! Mehrotra Predictor-Corrector Primal-Dual Interior-Point LP Solver
//! with AMD-ordered Sparse Cholesky Normal Equations and Gondzio Centrality Correctors.

use nalgebra::DVector;

use crate::amd::compute_amd_ordering;
use crate::cholesky::SparseLdlt;
use crate::simd::{
    axpy_relaxed, dot_relaxed, gondzio_centrality_target_relaxed, max_step_relaxed,
    mehrotra_rhs_relaxed, norm2_relaxed,
};
use crate::sparse::{SparseMatrix, SymPattern};

/// Standard-form Linear Program:
///   minimize    c^T x
///   subject to  A x = b,  x >= 0
pub struct LpProblem {
    pub a: SparseMatrix,
    pub b: Vec<f64>,
    pub c: Vec<f64>,
}

pub struct LpSolution {
    pub x: Vec<f64>,
    pub y: Vec<f64>,
    pub s: Vec<f64>,
    pub primal_obj: f64,
    pub dual_obj: f64,
    pub primal_res: f64,
    pub dual_res: f64,
    pub rel_gap: f64,
    pub iterations: usize,
    pub gondzio_accepted: usize,
    pub chol_nnz: usize,
    pub converged: bool,
}

/// Solves a standard-form LP via Mehrotra's predictor-corrector primal-dual IPM.
pub fn solve_lp_mehrotra(lp: &LpProblem, max_iters: usize, tol: f64) -> LpSolution {
    let m = lp.a.nrows;
    let n = lp.a.ncols;

    // 1. Symbolic phase: AMD ordering + symbolic sparse Cholesky of P*(A*A^T)*P^T
    let adj = lp.a.normal_eq_adjacency();
    let ordering = compute_amd_ordering(&adj);
    let sym_pat = SymPattern::build_permuted(&lp.a, &ordering.iperm);
    let mut ldlt = SparseLdlt::analyze(&sym_pat);
    let chol_nnz = ldlt.nnz_l();
    let mut m_vals = vec![0.0_f64; sym_pat.row_idx.len()];

    // Pre-allocated solver buffers
    let mut d2 = vec![1.0_f64; n];
    let mut rhs_y = vec![0.0_f64; m];
    let mut tmp_n = vec![0.0_f64; n];
    let mut scratch_b = vec![0.0_f64; m];
    let mut scratch_r = vec![0.0_f64; m];

    // 2. Mehrotra (1992) well-centered interior starting point via 1 Cholesky solve of A*A^T
    sym_pat.assemble_normal_eq(&lp.a, &d2, &ordering.iperm, 1e-8, &mut m_vals);
    ldlt.factorize(&sym_pat, &m_vals, 1e-12);

    // x0 = A^T (A A^T)^{-1} b
    let mut y_init = vec![0.0_f64; m];
    ldlt.solve_permuted_refined(
        &sym_pat,
        &m_vals,
        &ordering.perm,
        &lp.b,
        &mut y_init,
        &mut scratch_b,
        &mut scratch_r,
    );
    let mut x = vec![0.0_f64; n];
    lp.a.matvec_t(&y_init, &mut x);

    // y0 = (A A^T)^{-1} (A c), s0 = c - A^T y0
    let mut ac = vec![0.0_f64; m];
    lp.a.matvec(&lp.c, &mut ac);
    let mut y = vec![0.0_f64; m];
    ldlt.solve_permuted_refined(
        &sym_pat,
        &m_vals,
        &ordering.perm,
        &ac,
        &mut y,
        &mut scratch_b,
        &mut scratch_r,
    );
    let mut s = vec![0.0_f64; n];
    lp.a.matvec_t(&y, &mut tmp_n);
    for j in 0..n {
        s[j] = lp.c[j] - tmp_n[j];
    }

    // Shift x and s safely into the positive orthant (Mehrotra heuristic + nalgebra DVector norms)
    let min_x = x.iter().copied().fold(f64::INFINITY, f64::min);
    let min_s = s.iter().copied().fold(f64::INFINITY, f64::min);
    let dx0 = (-1.5 * min_x).max(0.0);
    let ds0 = (-1.5 * min_s).max(0.0);
    for j in 0..n {
        x[j] += dx0;
        s[j] += ds0;
    }
    let xs_dot = dot_relaxed(&x, &s);
    let sum_x: f64 = DVector::from_column_slice(&x).sum();
    let sum_s: f64 = DVector::from_column_slice(&s).sum();
    let dx_hat = 0.5 * xs_dot / sum_s.max(1.0);
    let ds_hat = 0.5 * xs_dot / sum_x.max(1.0);
    for j in 0..n {
        x[j] = (x[j] + dx_hat).max(1.0);
        s[j] = (s[j] + ds_hat).max(1.0);
    }

    let b_norm = 1.0 + norm2_relaxed(&lp.b);
    let c_norm = 1.0 + norm2_relaxed(&lp.c);

    // Residual & direction vectors
    let mut rp = vec![0.0_f64; m];
    let mut rd = vec![0.0_f64; n];
    let mut rxs = vec![0.0_f64; n];

    let mut dx_aff = vec![0.0_f64; n];
    let mut dy_aff = vec![0.0_f64; m];
    let mut ds_aff = vec![0.0_f64; n];

    let mut dx = vec![0.0_f64; n];
    let mut dy = vec![0.0_f64; m];
    let mut ds = vec![0.0_f64; n];

    let mut dx_c = vec![0.0_f64; n];
    let mut dy_c = vec![0.0_f64; m];
    let mut ds_c = vec![0.0_f64; n];
    let mut gondzio_t = vec![0.0_f64; n];

    let mut iterations = 0usize;
    let mut gondzio_accepted = 0usize;
    let mut converged = false;
    let mut primal_res = f64::INFINITY;
    let mut dual_res = f64::INFINITY;
    let mut rel_gap = f64::INFINITY;
    let mut primal_obj = 0.0;
    let mut dual_obj = 0.0;

    // Helper closure to solve KKT system using current sparse LDL^T factorization
    let solve_kkt = |ldlt: &SparseLdlt,
                     m_vals: &[f64],
                     x: &[f64],
                     s: &[f64],
                     d2: &[f64],
                     rp_in: &[f64],
                     rd_in: &[f64],
                     rxs_in: &[f64],
                     tmp_n: &mut [f64],
                     rhs_y: &mut [f64],
                     scratch_b: &mut [f64],
                     scratch_r: &mut [f64],
                     out_dx: &mut [f64],
                     out_dy: &mut [f64],
                     out_ds: &mut [f64]| {
        // rhs_y = rp + A * (d2 .* rd - rxs ./ s)
        for j in 0..n {
            tmp_n[j] = d2[j] * rd_in[j] - rxs_in[j] / s[j];
        }
        lp.a.matvec(tmp_n, rhs_y);
        for i in 0..m {
            rhs_y[i] += rp_in[i];
        }

        ldlt.solve_permuted_refined(
            &sym_pat,
            m_vals,
            &ordering.perm,
            rhs_y,
            out_dy,
            scratch_b,
            scratch_r,
        );

        // ds = rd - A^T * dy
        lp.a.matvec_t(out_dy, tmp_n);
        for j in 0..n {
            out_ds[j] = rd_in[j] - tmp_n[j];
            out_dx[j] = (rxs_in[j] - x[j] * out_ds[j]) / s[j];
        }
    };

    // 3. Main Mehrotra Predictor-Corrector + Gondzio Loop
    for iter in 0..max_iters {
        iterations = iter;

        // Compute KKT residuals
        lp.a.matvec(&x, &mut rp);
        for i in 0..m {
            rp[i] = lp.b[i] - rp[i];
        }
        lp.a.matvec_t(&y, &mut tmp_n);
        for j in 0..n {
            rd[j] = lp.c[j] - tmp_n[j] - s[j];
        }

        primal_obj = dot_relaxed(&lp.c, &x);
        dual_obj = dot_relaxed(&lp.b, &y);
        primal_res = norm2_relaxed(&rp) / b_norm;
        dual_res = norm2_relaxed(&rd) / c_norm;
        let mu = dot_relaxed(&x, &s) / (n as f64);
        rel_gap = (primal_obj - dual_obj).abs() / (1.0 + primal_obj.abs() + dual_obj.abs());

        if primal_res < tol && dual_res < tol && rel_gap < tol && mu < tol * 10.0 {
            converged = true;
            break;
        }

        // Scaling matrix D^2 = diag(x_j / s_j) clamped safely to prevent overflow/underflow
        for j in 0..n {
            d2[j] = (x[j] / s[j]).clamp(1e-12, 1e12);
        }

        // Dynamic regularization shrinks as we approach optimality
        let reg = (1e-11_f64).max(mu * 1e-10).min(1e-8);
        sym_pat.assemble_normal_eq(&lp.a, &d2, &ordering.iperm, reg, &mut m_vals);
        ldlt.factorize(&sym_pat, &m_vals, 1e-12);

        // --- Step A: Affine-Scaling Predictor ---
        for j in 0..n {
            rxs[j] = -x[j] * s[j];
        }
        solve_kkt(
            &ldlt,
            &m_vals,
            &x,
            &s,
            &d2,
            &rp,
            &rd,
            &rxs,
            &mut tmp_n,
            &mut rhs_y,
            &mut scratch_b,
            &mut scratch_r,
            &mut dx_aff,
            &mut dy_aff,
            &mut ds_aff,
        );

        let ap_aff = max_step_relaxed(&x, &dx_aff);
        let ad_aff = max_step_relaxed(&s, &ds_aff);

        // Affine complementarity mu_aff = (x + ap_aff*dx_aff)^T (s + ad_aff*ds_aff) / n
        let mut mu_aff = 0.0;
        for j in 0..n {
            mu_aff += (x[j] + ap_aff * dx_aff[j]) * (s[j] + ad_aff * ds_aff[j]);
        }
        mu_aff /= n as f64;

        // Mehrotra adaptive centering parameter sigma = (mu_aff / mu)^3
        let ratio = (mu_aff / mu.max(1e-30)).clamp(0.0, 1.0);
        let sigma = (ratio * ratio * ratio).clamp(1e-4, 0.95);
        let sigma_mu = sigma * mu;

        // --- Step B: Mehrotra Centering + Second-Order Corrector ---
        mehrotra_rhs_relaxed(&x, &s, &dx_aff, &ds_aff, sigma_mu, &mut rxs);
        solve_kkt(
            &ldlt,
            &m_vals,
            &x,
            &s,
            &d2,
            &rp,
            &rd,
            &rxs,
            &mut tmp_n,
            &mut rhs_y,
            &mut scratch_b,
            &mut scratch_r,
            &mut dx,
            &mut dy,
            &mut ds,
        );

        let mut ap = max_step_relaxed(&x, &dx);
        let mut ad = max_step_relaxed(&s, &ds);

        // --- Step C: Gondzio Multiple Centrality Correctors (up to 2 cheap back-solves) ---
        let zero_rp = vec![0.0_f64; m];
        let zero_rd = vec![0.0_f64; n];
        for _ in 0..2 {
            if ap >= 0.99 && ad >= 0.99 {
                break;
            }
            let ap_trial = (ap + 0.08).min(1.0);
            let ad_trial = (ad + 0.08).min(1.0);
            let lo = 0.1 * sigma_mu;
            let hi = 10.0 * sigma_mu;

            gondzio_centrality_target_relaxed(
                &x,
                &dx,
                &s,
                &ds,
                ap_trial,
                ad_trial,
                lo,
                hi,
                &mut gondzio_t,
            );

            solve_kkt(
                &ldlt,
                &m_vals,
                &x,
                &s,
                &d2,
                &zero_rp,
                &zero_rd,
                &gondzio_t,
                &mut tmp_n,
                &mut rhs_y,
                &mut scratch_b,
                &mut scratch_r,
                &mut dx_c,
                &mut dy_c,
                &mut ds_c,
            );

            // Evaluate trial combined direction
            for j in 0..n {
                tmp_n[j] = dx[j] + dx_c[j];
            }
            let ap_new = max_step_relaxed(&x, &tmp_n);
            for j in 0..n {
                tmp_n[j] = ds[j] + ds_c[j];
            }
            let ad_new = max_step_relaxed(&s, &tmp_n);

            if ap_new.min(ad_new) >= ap.min(ad) + 0.02 {
                axpy_relaxed(1.0, &dx_c, &mut dx);
                axpy_relaxed(1.0, &dy_c, &mut dy);
                axpy_relaxed(1.0, &ds_c, &mut ds);
                ap = ap_new;
                ad = ad_new;
                gondzio_accepted += 1;
            } else {
                break;
            }
        }

        // --- Step D: Fraction-to-the-Boundary Primal-Dual Step Update ---
        let tau = 0.995;
        let step_p = (tau * ap).min(1.0);
        let step_d = (tau * ad).min(1.0);

        axpy_relaxed(step_p, &dx, &mut x);
        axpy_relaxed(step_d, &dy, &mut y);
        axpy_relaxed(step_d, &ds, &mut s);

        // Keep strictly positive numerical floor
        for j in 0..n {
            if x[j] < 1e-14 {
                x[j] = 1e-14;
            }
            if s[j] < 1e-14 {
                s[j] = 1e-14;
            }
        }
    }

    LpSolution {
        x,
        y,
        s,
        primal_obj,
        dual_obj,
        primal_res,
        dual_res,
        rel_gap,
        iterations,
        gondzio_accepted,
        chol_nnz,
        converged,
    }
}
