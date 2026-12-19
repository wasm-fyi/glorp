#include "nystrom.hpp"
#include "eig_pinv.hpp"
#include <math.h>

namespace nystrom {

IndexVec select_uniform_landmarks(size_t n, size_t m) {
    IndexVec idx(m);
    for (size_t j = 0; j < m; ++j) {
        idx[j] = (j * n) / m;
    }
    return idx;
}

/* Greedy / ridge-leverage-score landmark selection: iteratively picks the point with highest
   conditional ridge leverage tau_i = k_ii - k_{i,S} (K_{S,S} + lambda I)^{-1} k_{S,i}. */
IndexVec select_leverage_landmarks(const DenseMatrix& K, size_t m, double lambda_rls) {
    const size_t n = K.rows;
    IndexVec chosen(m);
    IndexVec used(n);
    for (size_t i = 0; i < n; ++i) used[i] = 0;

    DoubleVec residual_diag(n);
    for (size_t i = 0; i < n; ++i) residual_diag[i] = K(i, i);

    for (size_t step = 0; step < m; ++step) {
        size_t best_i = 0;
        double best_score = -1.0;
        for (size_t i = 0; i < n; ++i) {
            if (used[i]) continue;
            double score = residual_diag[i] / (residual_diag[i] + lambda_rls);
            if (score > best_score) {
                best_score = score;
                best_i = i;
            }
        }
        chosen[step] = best_i;
        used[best_i] = 1;

        /* Update Schur-complement residual diagonals using (K_{S,S} + lambda I) */
        const size_t s_cnt = step + 1;
        DenseMatrix Wreg(s_cnt, s_cnt);
        for (size_t a = 0; a < s_cnt; ++a) {
            for (size_t b = 0; b < s_cnt; ++b) {
                Wreg(a, b) = K(chosen[a], chosen[b]) + (a == b ? lambda_rls : 0.0);
            }
        }
        DoubleVec rhs(s_cnt);
        DoubleVec sol(s_cnt);
        for (size_t i = 0; i < n; ++i) {
            if (used[i]) continue;
            for (size_t a = 0; a < s_cnt; ++a) rhs[a] = K(i, chosen[a]);
            if (cholesky_solve(Wreg, rhs, sol)) {
                double qf = 0.0;
                for (size_t a = 0; a < s_cnt; ++a) qf += rhs[a] * sol[a];
                double rem = K(i, i) - qf;
                residual_diag[i] = rem > 0.0 ? rem : 0.0;
            }
        }
    }
    return chosen;
}

NystromMetrics run_nystrom_eval(
    const DenseMatrix& K,
    const IndexVec& landmarks,
    const DoubleVec& y,
    double gamma_krr,
    DoubleVec& out_alpha
) {
    const size_t n = K.rows;
    const size_t m = landmarks.len;

    DenseMatrix C(n, m);
    DenseMatrix W(m, m);
    for (size_t i = 0; i < n; ++i) {
        for (size_t j = 0; j < m; ++j) {
            C(i, j) = K(i, landmarks[j]);
        }
    }
    for (size_t a = 0; a < m; ++a) {
        for (size_t b = 0; b < m; ++b) {
            W(a, b) = K(landmarks[a], landmarks[b]);
        }
    }

    SymFactorResult wf = factor_symmetric_core(W, 1.0e-10, 1.0e-12);

    /* Low-rank feature map Z = C * W^{-1/2} (n x m), so K_hat = Z * Z^T = C * W^+ * C^T */
    DenseMatrix Z(n, m);
    for (size_t i = 0; i < n; ++i) {
        for (size_t j = 0; j < m; ++j) {
            double s = 0.0;
            for (size_t k = 0; k < m; ++k) s += C(i, k) * wf.W_inv_sqrt(k, j);
            Z(i, j) = s;
        }
    }

    /* Evaluate ||K - Z*Z^T||_F / ||K||_F and trace error without materializing full Z*Z^T if not needed,
       or accumulate element-wise. */
    double err2 = 0.0, ref2 = 0.0, tr_hat = 0.0;
    for (size_t i = 0; i < n; ++i) {
        for (size_t j = i; j < n; ++j) {
            double k_hat = 0.0;
            for (size_t k = 0; k < m; ++k) k_hat += Z(i, k) * Z(j, k);
            double diff = K(i, j) - k_hat;
            double mult = (i == j) ? 1.0 : 2.0;
            err2 += mult * diff * diff;
            ref2 += mult * K(i, j) * K(i, j);
            if (i == j) tr_hat += k_hat;
        }
    }

    /* Solve Nystrom Kernel Ridge Regression: (Z*Z^T + gamma*I) alpha = y via Woodbury:
       alpha = (1/gamma) * (y - Z * (gamma*I_m + Z^T * Z)^{-1} * (Z^T * y)) */
    DenseMatrix M(m, m);
    for (size_t a = 0; a < m; ++a) {
        for (size_t b = a; b < m; ++b) {
            double s = (a == b) ? gamma_krr : 0.0;
            for (size_t i = 0; i < n; ++i) s += Z(i, a) * Z(i, b);
            M(a, b) = s;
            M(b, a) = s;
        }
    }
    DoubleVec zty(m);
    for (size_t a = 0; a < m; ++a) {
        double s = 0.0;
        for (size_t i = 0; i < n; ++i) s += Z(i, a) * y[i];
        zty[a] = s;
    }
    DoubleVec inner_sol(m);
    cholesky_solve(M, zty, inner_sol);

    const double inv_gamma = 1.0 / gamma_krr;
    for (size_t i = 0; i < n; ++i) {
        double z_sol = 0.0;
        for (size_t a = 0; a < m; ++a) z_sol += Z(i, a) * inner_sol[a];
        out_alpha[i] = inv_gamma * (y[i] - z_sol);
    }

    /* Verify Woodbury linear system residual ||(Z*Z^T + gamma*I) alpha - y||_2 / ||y||_2 */
    DoubleVec zta(m);
    for (size_t a = 0; a < m; ++a) {
        double s = 0.0;
        for (size_t i = 0; i < n; ++i) s += Z(i, a) * out_alpha[i];
        zta[a] = s;
    }
    double res2 = 0.0, y2 = 0.0, fit_mse = 0.0;
    for (size_t i = 0; i < n; ++i) {
        double pred = 0.0;
        for (size_t a = 0; a < m; ++a) pred += Z(i, a) * zta[a];
        double lhs = pred + gamma_krr * out_alpha[i];
        double r = lhs - y[i];
        double f = pred - y[i];
        res2 += r * r;
        y2 += y[i] * y[i];
        fit_mse += f * f;
    }

    NystromMetrics out;
    out.rel_frob_err = ref2 > 0.0 ? sqrt(err2 / ref2) : sqrt(err2);
    double tr_k = K.trace();
    out.rel_trace_err = tr_k > 0.0 ? fabs(tr_k - tr_hat) / tr_k : 0.0;
    out.woodbury_res = y2 > 0.0 ? sqrt(res2 / y2) : sqrt(res2);
    out.krr_fit_mse = fit_mse / static_cast<double>(n);
    out.kept_rank = wf.kept_rank;
    out.eig_sweeps = wf.sweeps;
    return out;
}

} // namespace nystrom
