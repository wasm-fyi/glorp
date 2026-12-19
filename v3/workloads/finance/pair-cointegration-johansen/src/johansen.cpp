#include "coint.hpp"
#include "glorp_shim.h"
#include <math.h>

/* Osterwald-Lenum 5% Trace critical values for r = 0..5 remaining cointegrating vectors (Case 3: unrestricted constant) */
static const double TRACE_CRIT_5PCT[6][6] = {
    { 3.84,  0.00,  0.00,  0.00,   0.00,   0.00 }, /* K=1 */
    {15.41,  3.84,  0.00,  0.00,   0.00,   0.00 }, /* K=2 */
    {29.68, 15.41,  3.84,  0.00,   0.00,   0.00 }, /* K=3 */
    {47.21, 29.68, 15.41,  3.84,   0.00,   0.00 }, /* K=4 */
    {68.52, 47.21, 29.68, 15.41,   3.84,   0.00 }, /* K=5 */
    {94.15, 68.52, 47.21, 29.68,  15.41,   3.84 }, /* K=6 */
};

JohansenResult run_johansen_test(const Matrix &prices, int vecm_lags) {
    JohansenResult res{};
    int N = prices.rows;
    int K = prices.cols;
    if (K > MAX_ASSETS) K = MAX_ASSETS;
    int p = (vecm_lags < 1) ? 1 : (vecm_lags > MAX_LAGS ? MAX_LAGS : vecm_lags);
    int start_t = p;
    int T = N - start_t;

    res.k_assets = K;
    res.t_eff = T;

    /* Build dY (T x K), Y_lag1 (T x K), and Z (T x (K*(p-1) + 1)) */
    int z_cols = K * (p - 1) + 1;
    Matrix dY = mat_alloc(T, K);
    Matrix Y1 = mat_alloc(T, K);
    Matrix Z  = mat_alloc(T, z_cols);

    for (int i = 0; i < T; i++) {
        int t = start_t + i;
        for (int c = 0; c < K; c++) {
            dY.at(i, c) = prices.at(t, c) - prices.at(t - 1, c);
            Y1.at(i, c) = prices.at(t - 1, c);
        }
        int zc = 0;
        for (int lag = 1; lag < p; lag++) {
            for (int c = 0; c < K; c++) {
                Z.at(i, zc++) = prices.at(t - lag, c) - prices.at(t - lag - 1, c);
            }
        }
        Z.at(i, zc) = 1.0; /* Unrestricted intercept */
    }

    /* Residualize dY and Y1 onto Z via Frisch-Waugh-Lovell OLS projection */
    Matrix R0 = mat_alloc(T, K);
    Matrix R1 = mat_alloc(T, K);
    double col_y[MAX_OBS];
    double col_res[MAX_OBS];
    double beta_tmp[32];

    for (int c = 0; c < K; c++) {
        for (int i = 0; i < T; i++) col_y[i] = dY.at(i, c);
        solve_ols(Z, col_y, beta_tmp, col_res, nullptr);
        for (int i = 0; i < T; i++) R0.at(i, c) = col_res[i];

        for (int i = 0; i < T; i++) col_y[i] = Y1.at(i, c);
        solve_ols(Z, col_y, beta_tmp, col_res, nullptr);
        for (int i = 0; i < T; i++) R1.at(i, c) = col_res[i];
    }

    double inv_T = 1.0 / (double)T;
    Matrix S00 = mat_alloc(K, K);
    Matrix S01 = mat_alloc(K, K);
    Matrix S10 = mat_alloc(K, K);
    Matrix S11 = mat_alloc(K, K);

    mat_xt_y(R0, R0, S00, inv_T);
    mat_xt_y(R0, R1, S01, inv_T);
    mat_xt_y(R1, R0, S10, inv_T);
    mat_xt_y(R1, R1, S11, inv_T);

    for (int i = 0; i < K; i++) {
        S00.at(i, i) += 1e-10;
        S11.at(i, i) += 1e-10;
    }

    Matrix L00 = mat_alloc(K, K);
    cholesky_decomp(S00, L00);
    Matrix S00_inv = mat_alloc(K, K);
    invert_spd_from_chol(L00, S00_inv);

    Matrix S11_inv_sqrt = mat_alloc(K, K);
    inv_sqrt_spd(S11, S11_inv_sqrt);

    /* M = S11^{-1/2} * S10 * S00^{-1} * S01 * S11^{-1/2} */
    Matrix T1 = mat_alloc(K, K);
    Matrix T2 = mat_alloc(K, K);
    Matrix T3 = mat_alloc(K, K);
    Matrix M  = mat_alloc(K, K);

    mat_mul(S11_inv_sqrt, S10, T1);
    mat_mul(T1, S00_inv, T2);
    mat_mul(T2, S01, T3);
    mat_mul(T3, S11_inv_sqrt, M);

    /* Symmetrize M to suppress numerical asymmetry */
    for (int i = 0; i < K; i++) {
        for (int j = i + 1; j < K; j++) {
            double avg = 0.5 * (M.at(i, j) + M.at(j, i));
            M.at(i, j) = avg;
            M.at(j, i) = avg;
        }
    }

    Matrix V = mat_alloc(K, K);
    jacobi_eigen_sym(M, res.eigenvalues, V);

    for (int i = 0; i < K; i++) {
        if (res.eigenvalues[i] < 0.0) res.eigenvalues[i] = 0.0;
        if (res.eigenvalues[i] > 0.999999) res.eigenvalues[i] = 0.999999;
    }

    /* Compute trace & max-eigenvalue LR statistics */
    for (int r = K - 1; r >= 0; r--) {
        double l_term = -log(1.0 - res.eigenvalues[r]) * (double)T;
        res.max_eig_stats[r] = l_term;
        res.trace_stats[r] = l_term + ((r + 1 < K) ? res.trace_stats[r + 1] : 0.0);
    }

    int rank = 0;
    for (int r = 0; r < K; r++) {
        if (res.trace_stats[r] > TRACE_CRIT_5PCT[K - 1][r]) {
            rank = r + 1;
        } else {
            break;
        }
    }
    res.estimated_rank = rank;

    /* Extract normalized cointegrating vector beta_0 = S11^{-1/2} * V[:, 0] and alpha_0 = S01 * beta_0 */
    Matrix Beta = mat_alloc(K, K);
    mat_mul(S11_inv_sqrt, V, Beta);
    double norm0 = (fabs(Beta.at(0, 0)) > 1e-8) ? Beta.at(0, 0) : 1.0;
    for (int i = 0; i < K; i++) {
        res.beta_top[i] = Beta.at(i, 0) / norm0;
    }
    for (int i = 0; i < K; i++) {
        double a = 0.0;
        for (int j = 0; j < K; j++) {
            a += S01.at(i, j) * res.beta_top[j];
        }
        res.alpha_top[i] = a;
    }
    return res;
}
