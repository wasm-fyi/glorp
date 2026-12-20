#include "lw_shrink.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

LedoitWolfState lw_alloc(size_t T, size_t N) {
    LedoitWolfState st;
    __builtin_memset(&st, 0, sizeof(st));
    st.T = T;
    st.N = N;
    st.returns_col = (double *)glorp_malloc(N * T * sizeof(double));
    st.sample_cov  = (double *)glorp_malloc(N * N * sizeof(double));
    st.target_cov  = (double *)glorp_malloc(N * N * sizeof(double));
    st.shrunk_cov  = (double *)glorp_malloc(N * N * sizeof(double));
    return st;
}

static double rand_uniform(uint64_t *rng) {
    return (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
}

static double rand_normal(uint64_t *rng) {
    /* Box-Muller via Irwin-Hall / CLT sum of 12 uniforms for fast zero-trig determinism */
    double sum = -6.0;
    for (int k = 0; k < 12; k++) {
        sum += rand_uniform(rng);
    }
    return sum;
}

void lw_generate_panel(LedoitWolfState *st, uint64_t seed, double factor_vol, double idio_vol, int n_factors) {
    uint64_t rng = seed;
    size_t T = st->T;
    size_t N = st->N;

    double *loadings = (double *)glorp_malloc(N * (size_t)n_factors * sizeof(double));
    double *factors  = (double *)glorp_malloc(T * (size_t)n_factors * sizeof(double));

    for (size_t i = 0; i < N; i++) {
        for (int f = 0; f < n_factors; f++) {
            double sector_bias = ((int)(i % (size_t)n_factors) == f) ? 0.65 : 0.15;
            loadings[i * (size_t)n_factors + (size_t)f] = sector_bias + 0.35 * rand_uniform(&rng);
        }
    }
    for (size_t t = 0; t < T; t++) {
        for (int f = 0; f < n_factors; f++) {
            factors[t * (size_t)n_factors + (size_t)f] = factor_vol * rand_normal(&rng);
        }
    }

    for (size_t i = 0; i < N; i++) {
        double *col = &st->returns_col[i * T];
        double sum = 0.0;
        double asset_idio = idio_vol * (0.7 + 0.6 * ((double)(i & 7u) / 7.0));
        for (size_t t = 0; t < T; t++) {
            double r = 0.0003;
            for (int f = 0; f < n_factors; f++) {
                r += loadings[i * (size_t)n_factors + (size_t)f] * factors[t * (size_t)n_factors + (size_t)f];
            }
            r += asset_idio * rand_normal(&rng);
            col[t] = r;
            sum += r;
        }
        double mean = sum / (double)T;
        v128_t mean_v = wasm_f64x2_splat(mean);
        for (size_t t = 0; t < T; t += 2) {
            v128_t v = wasm_v128_load(&col[t]);
            wasm_v128_store(&col[t], wasm_f64x2_sub(v, mean_v));
        }
    }
}

void lw_estimate_shrinkage(LedoitWolfState *st) {
    const size_t T = st->T;
    const size_t N = st->N;
    const double invT = 1.0 / (double)T;

    /* 1. Sample covariance S = (1/T) Y^T Y using SIMD128 f64x2 */
    for (size_t i = 0; i < N; i++) {
        const double *ci = &st->returns_col[i * T];
        for (size_t j = i; j < N; j++) {
            const double *cj = &st->returns_col[j * T];
            v128_t acc = wasm_f64x2_splat(0.0);
            for (size_t t = 0; t < T; t += 2) {
                v128_t a = wasm_v128_load(&ci[t]);
                v128_t b = wasm_v128_load(&cj[t]);
                acc = wasm_f64x2_add(acc, wasm_f64x2_mul(a, b));
            }
            double dot = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            double cov = dot * invT;
            st->sample_cov[i * N + j] = cov;
            st->sample_cov[j * N + i] = cov;
        }
    }

    /* 2. Asset std devs and constant-correlation r_bar */
    double *std_dev = (double *)glorp_malloc(N * sizeof(double));
    for (size_t i = 0; i < N; i++) {
        double v = st->sample_cov[i * N + i];
        std_dev[i] = sqrt(v > 1e-18 ? v : 1e-18);
    }

    double corr_sum = 0.0;
    for (size_t i = 0; i < N; i++) {
        for (size_t j = i + 1; j < N; j++) {
            corr_sum += st->sample_cov[i * N + j] / (std_dev[i] * std_dev[j]);
        }
    }
    double r_bar = (2.0 * corr_sum) / (double)(N * (N - 1));
    st->r_bar = r_bar;

    /* 3. Target matrix F */
    for (size_t i = 0; i < N; i++) {
        st->target_cov[i * N + i] = st->sample_cov[i * N + i];
        for (size_t j = i + 1; j < N; j++) {
            double f_ij = r_bar * std_dev[i] * std_dev[j];
            st->target_cov[i * N + j] = f_ij;
            st->target_cov[j * N + i] = f_ij;
        }
    }

    /* 4. Ledoit-Wolf analytical pi_hat, rho_hat, gamma_hat */
    double pi_hat = 0.0;
    double rho_offdiag = 0.0;
    double pi_diag = 0.0;
    double gamma_hat = 0.0;

    for (size_t i = 0; i < N; i++) {
        const double *ci = &st->returns_col[i * T];
        const double s_ii = st->sample_cov[i * N + i];
        const v128_t s_ii_v = wasm_f64x2_splat(s_ii);

        /* Diagonal pi_ii */
        v128_t acc_pii = wasm_f64x2_splat(0.0);
        for (size_t t = 0; t < T; t += 2) {
            v128_t yi = wasm_v128_load(&ci[t]);
            v128_t d = wasm_f64x2_sub(wasm_f64x2_mul(yi, yi), s_ii_v);
            acc_pii = wasm_f64x2_add(acc_pii, wasm_f64x2_mul(d, d));
        }
        double pii = (wasm_f64x2_extract_lane(acc_pii, 0) + wasm_f64x2_extract_lane(acc_pii, 1)) * invT;
        pi_diag += pii;
        pi_hat += pii;

        for (size_t j = i + 1; j < N; j++) {
            const double *cj = &st->returns_col[j * T];
            const double s_jj = st->sample_cov[j * N + j];
            const double s_ij = st->sample_cov[i * N + j];
            const v128_t s_jj_v = wasm_f64x2_splat(s_jj);
            const v128_t s_ij_v = wasm_f64x2_splat(s_ij);

            v128_t acc_pij = wasm_f64x2_splat(0.0);
            v128_t acc_thi = wasm_f64x2_splat(0.0);
            v128_t acc_thj = wasm_f64x2_splat(0.0);
            for (size_t t = 0; t < T; t += 2) {
                v128_t yi = wasm_v128_load(&ci[t]);
                v128_t yj = wasm_v128_load(&cj[t]);
                v128_t yij = wasm_f64x2_sub(wasm_f64x2_mul(yi, yj), s_ij_v);
                v128_t yii = wasm_f64x2_sub(wasm_f64x2_mul(yi, yi), s_ii_v);
                v128_t yjj = wasm_f64x2_sub(wasm_f64x2_mul(yj, yj), s_jj_v);

                acc_pij = wasm_f64x2_add(acc_pij, wasm_f64x2_mul(yij, yij));
                acc_thi = wasm_f64x2_add(acc_thi, wasm_f64x2_mul(yii, yij));
                acc_thj = wasm_f64x2_add(acc_thj, wasm_f64x2_mul(yjj, yij));
            }

            double pij = (wasm_f64x2_extract_lane(acc_pij, 0) + wasm_f64x2_extract_lane(acc_pij, 1)) * invT;
            double th_i = (wasm_f64x2_extract_lane(acc_thi, 0) + wasm_f64x2_extract_lane(acc_thi, 1)) * invT;
            double th_j = (wasm_f64x2_extract_lane(acc_thj, 0) + wasm_f64x2_extract_lane(acc_thj, 1)) * invT;

            pi_hat += 2.0 * pij;
            double ratio_ji = std_dev[j] / std_dev[i];
            double ratio_ij = std_dev[i] / std_dev[j];
            rho_offdiag += r_bar * (ratio_ji * th_i + ratio_ij * th_j);

            double diff_fs = st->target_cov[i * N + j] - s_ij;
            gamma_hat += 2.0 * diff_fs * diff_fs;
        }
    }

    double rho_hat = pi_diag + rho_offdiag;
    double kappa = (gamma_hat > 1e-18) ? (pi_hat - rho_hat) / gamma_hat : 0.0;
    double delta = kappa * invT;
    if (delta < 0.0) delta = 0.0;
    if (delta > 1.0) delta = 1.0;

    st->pi_hat = pi_hat;
    st->rho_hat = rho_hat;
    st->gamma_hat = gamma_hat;
    st->delta = delta;

    /* 5. Mix Sigma_hat = delta * F + (1 - delta) * S via SIMD128 f64x2 */
    const v128_t d_v = wasm_f64x2_splat(delta);
    const v128_t one_m_d_v = wasm_f64x2_splat(1.0 - delta);
    const size_t total = N * N;
    for (size_t k = 0; k < total; k += 2) {
        v128_t f_v = wasm_v128_load(&st->target_cov[k]);
        v128_t s_v = wasm_v128_load(&st->sample_cov[k]);
        v128_t res = wasm_f64x2_add(wasm_f64x2_mul(d_v, f_v), wasm_f64x2_mul(one_m_d_v, s_v));
        wasm_v128_store(&st->shrunk_cov[k], res);
    }
}
