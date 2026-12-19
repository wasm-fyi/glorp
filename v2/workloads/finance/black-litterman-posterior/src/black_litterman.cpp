#include "black_litterman.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace glorp::bl {

Matrix build_factor_covariance(const Matrix &B, const Matrix &F_cov, const double *idio_var) {
    const int n = B.rows;
    const int f = F_cov.rows;
    Matrix BF = Matrix::create(n, f);
    mat_mul(B, F_cov, BF);

    Matrix sigma = Matrix::create(n, n);
    mat_mul_transB(BF, B, sigma);
    for (int i = 0; i < n; i++) {
        sigma.at(i, i) += idio_var[i];
    }
    return sigma;
}

BLResult solve_black_litterman(
    const Matrix &sigma,
    const double *w_mkt,
    double delta,
    double tau,
    const ViewSet &views,
    bool idzorek_confidence
) {
    const int n = sigma.rows;
    const int k = views.k;

    BLResult res{};
    res.ok = false;
    res.pi = static_cast<double *>(glorp_calloc(static_cast<size_t>(n), sizeof(double)));
    res.er_posterior = static_cast<double *>(glorp_calloc(static_cast<size_t>(n), sizeof(double)));
    res.er_canonical = static_cast<double *>(glorp_calloc(static_cast<size_t>(n), sizeof(double)));
    res.w_unconstrained = static_cast<double *>(glorp_calloc(static_cast<size_t>(n), sizeof(double)));
    res.omega_diag = static_cast<double *>(glorp_calloc(static_cast<size_t>(k > 0 ? k : 1), sizeof(double)));
    res.sigma_bl = Matrix::create(n, n);

    // 1. Reverse-optimized equilibrium prior excess returns: Pi = delta * Sigma * w_mkt
    mat_vec_mul(sigma, w_mkt, res.pi);
    for (int i = 0; i < n; i++) {
        res.pi[i] *= delta;
    }

    // 2. Scaled prior uncertainty covariance: tau * Sigma and its inverse
    Matrix tau_sigma = Matrix::create(n, n);
    for (int i = 0; i < n * n; i++) {
        tau_sigma.data[i] = tau * sigma.data[i];
    }
    Matrix tau_sigma_inv = Matrix::create(n, n);
    if (!cholesky_invert_spd(tau_sigma, tau_sigma_inv)) {
        return res;
    }

    // Handle zero-view edge case cleanly (recovers exact equilibrium prior & weights)
    if (k == 0) {
        for (int i = 0; i < n; i++) {
            res.er_posterior[i] = res.pi[i];
            res.er_canonical[i] = res.pi[i];
            for (int j = 0; j < n; j++) {
                res.sigma_bl.at(i, j) = sigma.at(i, j) + tau_sigma.at(i, j);
            }
        }
        Matrix scaled_cov = Matrix::create(n, n);
        for (int i = 0; i < n * n; i++) scaled_cov.data[i] = delta * res.sigma_bl.data[i];
        Matrix L = Matrix::create(n, n);
        if (!cholesky_decompose(scaled_cov, L)) return res;
        cholesky_solve_vec(L, res.er_posterior, res.w_unconstrained);
        res.ok = true;
        return res;
    }

    // 3. View uncertainty diagonal matrix Omega = diag(omega_i)
    Matrix P_tau_sigma = Matrix::create(k, n);
    mat_mul(views.P, tau_sigma, P_tau_sigma);
    Matrix P_tau_sigma_Pt = Matrix::create(k, k);
    mat_mul_transB(P_tau_sigma, views.P, P_tau_sigma_Pt);

    for (int i = 0; i < k; i++) {
        double p_var = P_tau_sigma_Pt.at(i, i);
        if (idzorek_confidence) {
            double c = views.conf[i];
            if (c < 0.01) c = 0.01;
            if (c > 0.995) c = 0.995;
            res.omega_diag[i] = ((1.0 - c) / c) * p_var;
        } else {
            res.omega_diag[i] = p_var;
        }
        if (res.omega_diag[i] < 1e-12) res.omega_diag[i] = 1e-12;
    }

    // 4. Precision (Master) Black-Litterman posterior:
    //    H = (tau*Sigma)^{-1} + P^T * Omega^{-1} * P
    //    rhs = (tau*Sigma)^{-1} * Pi + P^T * Omega^{-1} * Q
    //    E[R] = H^{-1} * rhs,  Sigma_BL = Sigma + H^{-1}
    Matrix H = Matrix::create(n, n);
    for (int i = 0; i < n * n; i++) H.data[i] = tau_sigma_inv.data[i];

    for (int m = 0; m < k; m++) {
        double inv_om = 1.0 / res.omega_diag[m];
        const double *pm = views.P.data + m * n;
        for (int i = 0; i < n; i++) {
            double pmi = pm[i] * inv_om;
            for (int j = 0; j < n; j++) {
                H.at(i, j) += pmi * pm[j];
            }
        }
    }

    double *rhs = static_cast<double *>(glorp_calloc(static_cast<size_t>(n), sizeof(double)));
    mat_vec_mul(tau_sigma_inv, res.pi, rhs);
    for (int m = 0; m < k; m++) {
        double wq = views.Q[m] / res.omega_diag[m];
        const double *pm = views.P.data + m * n;
        for (int i = 0; i < n; i++) {
            rhs[i] += pm[i] * wq;
        }
    }

    Matrix H_inv = Matrix::create(n, n);
    if (!cholesky_invert_spd(H, H_inv)) {
        return res;
    }
    mat_vec_mul(H_inv, rhs, res.er_posterior);

    for (int i = 0; i < n * n; i++) {
        res.sigma_bl.data[i] = sigma.data[i] + H_inv.data[i];
    }

    // 5. Canonical Woodbury form cross-check:
    //    E[R] = Pi + tau*Sigma*P^T * (P*tau*Sigma*P^T + Omega)^{-1} * (Q - P*Pi)
    Matrix S = Matrix::create(k, k);
    for (int i = 0; i < k * k; i++) S.data[i] = P_tau_sigma_Pt.data[i];
    for (int i = 0; i < k; i++) S.at(i, i) += res.omega_diag[i];

    Matrix L_S = Matrix::create(k, k);
    if (!cholesky_decompose(S, L_S)) {
        return res;
    }
    double *P_pi = static_cast<double *>(glorp_malloc(static_cast<size_t>(k) * sizeof(double)));
    mat_vec_mul(views.P, res.pi, P_pi);
    double *innov = static_cast<double *>(glorp_malloc(static_cast<size_t>(k) * sizeof(double)));
    for (int i = 0; i < k; i++) innov[i] = views.Q[i] - P_pi[i];

    double *S_inv_innov = static_cast<double *>(glorp_malloc(static_cast<size_t>(k) * sizeof(double)));
    cholesky_solve_vec(L_S, innov, S_inv_innov);

    Matrix tau_sigma_Pt = P_tau_sigma.transpose();
    double *adj = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    mat_vec_mul(tau_sigma_Pt, S_inv_innov, adj);

    double max_diff = 0.0;
    for (int i = 0; i < n; i++) {
        res.er_canonical[i] = res.pi[i] + adj[i];
        double d = fabs(res.er_posterior[i] - res.er_canonical[i]);
        if (d > max_diff) max_diff = d;
    }
    res.max_formula_diff = max_diff;

    // 6. Unconstrained MVO portfolio weights: w* = (delta * Sigma_BL)^{-1} * E[R]
    Matrix scaled_bl = Matrix::create(n, n);
    for (int i = 0; i < n * n; i++) scaled_bl.data[i] = delta * res.sigma_bl.data[i];
    Matrix L_bl = Matrix::create(n, n);
    if (!cholesky_decompose(scaled_bl, L_bl)) {
        return res;
    }
    cholesky_solve_vec(L_bl, res.er_posterior, res.w_unconstrained);
    res.ok = true;
    return res;
}

} // namespace glorp::bl
