#include "gmm.hpp"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static constexpr double LOG_2PI = 1.8378770664093453;

GmmModel gmm_init_kmeanspp(const Dataset &ds, int32_t K, double reg_eps, uint64_t seed) {
    GmmModel m;
    m.K = K;
    m.D = ds.D;
    m.reg_eps = reg_eps;
    m.weights = ArenaBuf<double>::alloc(K);
    m.means = ArenaBuf<double>::alloc(K * ds.D);
    m.cov = ArenaBuf<double>::alloc(K * ds.D * ds.D);
    m.chol_L = ArenaBuf<double>::alloc(K * ds.D * ds.D);
    m.log_det = ArenaBuf<double>::alloc(K);

    // Deterministic farthest-first / K-means++ center selection
    uint64_t rng = seed;
    int32_t first_idx = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(ds.N));
    memcpy(&m.means[0], ds.row(first_idx), static_cast<size_t>(ds.D) * sizeof(double));

    ArenaBuf<double> min_d2 = ArenaBuf<double>::alloc(ds.N);
    for (int32_t n = 0; n < ds.N; n++) {
        min_d2[n] = 1e300;
    }

    for (int32_t k = 1; k < K; k++) {
        const double *prev_mu = &m.means[(k - 1) * ds.D];
        double total_d2 = 0.0;
        for (int32_t n = 0; n < ds.N; n++) {
            const double *x = ds.row(n);
            double d2 = 0.0;
            for (int32_t d = 0; d < ds.D; d++) {
                double diff = x[d] - prev_mu[d];
                d2 += diff * diff;
            }
            if (d2 < min_d2[n]) min_d2[n] = d2;
            total_d2 += min_d2[n];
        }
        double u = static_cast<double>(glorp_splitmix64(&rng) & 0xFFFFFFFFULL) / 4294967296.0;
        double target = u * total_d2;
        double acc = 0.0;
        int32_t chosen = ds.N - 1;
        for (int32_t n = 0; n < ds.N; n++) {
            acc += min_d2[n];
            if (acc >= target) {
                chosen = n;
                break;
            }
        }
        memcpy(&m.means[k * ds.D], ds.row(chosen), static_cast<size_t>(ds.D) * sizeof(double));
    }

    // Initialize isotropic covariance scaled to empirical feature variance
    ArenaBuf<double> global_mean = ArenaBuf<double>::alloc(ds.D);
    for (int32_t n = 0; n < ds.N; n++) {
        const double *x = ds.row(n);
        for (int32_t d = 0; d < ds.D; d++) {
            global_mean[d] += x[d];
        }
    }
    for (int32_t d = 0; d < ds.D; d++) {
        global_mean[d] /= static_cast<double>(ds.N);
    }
    ArenaBuf<double> diag_var = ArenaBuf<double>::alloc(ds.D);
    for (int32_t n = 0; n < ds.N; n++) {
        const double *x = ds.row(n);
        for (int32_t d = 0; d < ds.D; d++) {
            double diff = x[d] - global_mean[d];
            diag_var[d] += diff * diff;
        }
    }
    for (int32_t d = 0; d < ds.D; d++) {
        diag_var[d] = diag_var[d] / static_cast<double>(ds.N) + reg_eps;
    }

    for (int32_t k = 0; k < K; k++) {
        m.weights[k] = 1.0 / static_cast<double>(K);
        double *ck = &m.cov[k * ds.D * ds.D];
        for (int32_t d = 0; d < ds.D; d++) {
            ck[d * ds.D + d] = diag_var[d];
        }
        if (!cholesky_decompose(ck, &m.chol_L[k * ds.D * ds.D], ds.D, 0.0, &m.log_det[k])) {
            __builtin_trap();
        }
    }
    return m;
}

struct EmScratch {
    ArenaBuf<double> resp;      // [N * K]
    ArenaBuf<double> log_probs; // [K]
    ArenaBuf<double> z_tmp;     // [D]
    ArenaBuf<double> diff_tmp;  // [D]
    ArenaBuf<double> nk;        // [K]
};

static double run_e_step(const GmmModel &m, const Dataset &ds, EmScratch &sc) {
    double total_ll = 0.0;
    const double d_log2pi = static_cast<double>(ds.D) * LOG_2PI;

    for (int32_t n = 0; n < ds.N; n++) {
        const double *x = ds.row(n);
        for (int32_t k = 0; k < m.K; k++) {
            const double *mu = &m.means[k * ds.D];
            const double *L = &m.chol_L[k * ds.D * ds.D];
            double m2 = mahalanobis_sq(x, mu, L, ds.D, sc.z_tmp.data);
            double log_w = log(m.weights[k] > 1e-12 ? m.weights[k] : 1e-12);
            sc.log_probs[k] = log_w - 0.5 * (d_log2pi + m.log_det[k] + m2);
        }
        double lse = log_sum_exp(sc.log_probs.data, m.K);
        total_ll += lse;
        double *r_row = &sc.resp[n * m.K];
        for (int32_t k = 0; k < m.K; k++) {
            r_row[k] = exp(sc.log_probs[k] - lse);
        }
    }
    return total_ll;
}

static void run_m_step(GmmModel &m, const Dataset &ds, EmScratch &sc) {
    for (int32_t k = 0; k < m.K; k++) sc.nk[k] = 0.0;
    for (int32_t i = 0; i < m.K * ds.D; i++) m.means[i] = 0.0;

    for (int32_t n = 0; n < ds.N; n++) {
        const double *x = ds.row(n);
        const double *r_row = &sc.resp[n * m.K];
        for (int32_t k = 0; k < m.K; k++) {
            double g = r_row[k];
            sc.nk[k] += g;
            double *mu = &m.means[k * ds.D];
            for (int32_t d = 0; d < ds.D; d++) {
                mu[d] += g * x[d];
            }
        }
    }

    for (int32_t k = 0; k < m.K; k++) {
        double eff_n = (sc.nk[k] > 1e-9) ? sc.nk[k] : 1e-9;
        m.weights[k] = eff_n / static_cast<double>(ds.N);
        double inv_nk = 1.0 / eff_n;
        double *mu = &m.means[k * ds.D];
        for (int32_t d = 0; d < ds.D; d++) {
            mu[d] *= inv_nk;
        }
    }

    for (int32_t i = 0; i < m.K * ds.D * ds.D; i++) m.cov[i] = 0.0;

    for (int32_t n = 0; n < ds.N; n++) {
        const double *x = ds.row(n);
        const double *r_row = &sc.resp[n * m.K];
        for (int32_t k = 0; k < m.K; k++) {
            double g = r_row[k];
            if (g < 1e-14) continue;
            const double *mu = &m.means[k * ds.D];
            for (int32_t d = 0; d < ds.D; d++) {
                sc.diff_tmp[d] = x[d] - mu[d];
            }
            accum_weighted_outer(&m.cov[k * ds.D * ds.D], sc.diff_tmp.data, g, ds.D);
        }
    }

    for (int32_t k = 0; k < m.K; k++) {
        double eff_n = (sc.nk[k] > 1e-9) ? sc.nk[k] : 1e-9;
        double inv_nk = 1.0 / eff_n;
        double *ck = &m.cov[k * ds.D * ds.D];
        for (int32_t i = 0; i < ds.D * ds.D; i++) {
            ck[i] *= inv_nk;
        }
        for (int32_t d = 0; d < ds.D; d++) {
            ck[d * ds.D + d] += m.reg_eps;
        }
        if (!cholesky_decompose(ck, &m.chol_L[k * ds.D * ds.D], ds.D, 0.0, &m.log_det[k])) {
            __builtin_trap();
        }
    }
}

/* Tail-recursive EM loop using Wasm 3.0 `return_call` */
static int32_t em_loop_tail(
    GmmModel &m,
    const Dataset &ds,
    EmScratch &sc,
    int32_t iter,
    int32_t max_iters,
    double tol,
    double prev_ll,
    double *out_ll
) {
    if (iter >= max_iters) {
        *out_ll = prev_ll;
        return iter;
    }
    run_m_step(m, ds, sc);
    double cur_ll = run_e_step(m, ds, sc);
    if (cur_ll + 1e-6 < prev_ll) {
        __builtin_trap(); // EM log-likelihood must be monotonically non-decreasing
    }
    if (fabs(cur_ll - prev_ll) <= tol) {
        *out_ll = cur_ll;
        return iter + 1;
    }
    __attribute__((musttail))
    return em_loop_tail(m, ds, sc, iter + 1, max_iters, tol, cur_ll, out_ll);
}

EmStats gmm_fit_em(GmmModel &model, const Dataset &ds, int32_t max_iters, double tol) {
    EmScratch sc;
    sc.resp = ArenaBuf<double>::alloc(ds.N * model.K);
    sc.log_probs = ArenaBuf<double>::alloc(model.K);
    sc.z_tmp = ArenaBuf<double>::alloc(ds.D);
    sc.diff_tmp = ArenaBuf<double>::alloc(ds.D);
    sc.nk = ArenaBuf<double>::alloc(model.K);

    double init_ll = run_e_step(model, ds, sc);
    double final_ll = init_ll;
    int32_t iters = em_loop_tail(model, ds, sc, 0, max_iters, tol, init_ll, &final_ll);

    // Compute BIC = -2 * LL + num_params * log(N)
    int32_t num_cov_params = (model.D * (model.D + 1)) / 2;
    int32_t num_params = (model.K - 1) + model.K * model.D + model.K * num_cov_params;
    double bic = -2.0 * final_ll + static_cast<double>(num_params) * log(static_cast<double>(ds.N));

    // Quantize responsibilities & parameters for bit-exact XXH64 verification
    ArenaBuf<int64_t> resp_q = ArenaBuf<int64_t>::alloc(ds.N * model.K);
    for (int32_t i = 0; i < ds.N * model.K; i++) {
        resp_q[i] = static_cast<int64_t>(sc.resp[i] * 1000000.0 + 0.5);
    }
    ArenaBuf<int64_t> param_q = ArenaBuf<int64_t>::alloc(model.K + model.K * model.D + model.K);
    int32_t p = 0;
    for (int32_t k = 0; k < model.K; k++) {
        param_q[p++] = static_cast<int64_t>(model.weights[k] * 1000000.0 + 0.5);
    }
    for (int32_t i = 0; i < model.K * model.D; i++) {
        double v = model.means[i] * 100000.0;
        param_q[p++] = static_cast<int64_t>(v >= 0.0 ? v + 0.5 : v - 0.5);
    }
    for (int32_t k = 0; k < model.K; k++) {
        double v = model.log_det[k] * 100000.0;
        param_q[p++] = static_cast<int64_t>(v >= 0.0 ? v + 0.5 : v - 0.5);
    }

    EmStats st;
    st.init_log_likelihood = init_ll;
    st.log_likelihood = final_ll;
    st.bic = bic;
    st.iters = iters;
    st.resp_hash = XXH64(resp_q.data, static_cast<size_t>(resp_q.len) * sizeof(int64_t), 0x6AA00001ULL);
    st.param_hash = XXH64(param_q.data, static_cast<size_t>(param_q.len) * sizeof(int64_t), 0x6AA00002ULL);
    return st;
}
