#include "gmm_em.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static inline float hsum_f32x4(v128_t v) {
    v128_t shuf = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v128_t sums = wasm_f32x4_add(v, shuf);
    v128_t shuf2 = wasm_i32x4_shuffle(sums, sums, 1, 0, 3, 2);
    return wasm_f32x4_extract_lane(wasm_f32x4_add(sums, shuf2), 0);
}

static void cholesky_invert_precision(
    const float cov[FCS_DIM][FCS_DIM],
    float linv[FCS_DIM][FCS_DIM],
    float *out_log_det) {
    float L[FCS_DIM][FCS_DIM];
    memset(L, 0, sizeof(L));
    memset(linv, 0, sizeof(float) * FCS_DIM * FCS_DIM);

    for (int32_t i = 0; i < FCS_DIM; ++i) {
        for (int32_t j = 0; j <= i; ++j) {
            float sum = cov[i][j];
            for (int32_t k = 0; k < j; ++k) {
                sum -= L[i][k] * L[j][k];
            }
            if (i == j) {
                if (sum < 1e-4f) sum = 1e-4f;
                L[i][j] = sqrtf(sum);
            } else {
                L[i][j] = sum / L[j][j];
            }
        }
    }

    float log_det = 0.0f;
    for (int32_t i = 0; i < FCS_DIM; ++i) {
        log_det += 2.0f * logf(L[i][i]);
        linv[i][i] = 1.0f / L[i][i];
        for (int32_t j = 0; j < i; ++j) {
            float s = 0.0f;
            for (int32_t k = j; k < i; ++k) {
                s += L[i][k] * linv[k][j];
            }
            linv[i][j] = -s / L[i][i];
        }
    }
    *out_log_det = log_det;
}

/// Relaxed-SIMD 12-D Mahalanobis squared distance: || L^{-1} (x - mu) ||^2
static inline float mahalanobis_relaxed_simd(
    const float *x,
    const float *mu,
    const float linv[FCS_DIM][FCS_DIM]) {
    v128_t x0 = wasm_v128_load(&x[0]);
    v128_t x1 = wasm_v128_load(&x[4]);
    v128_t x2 = wasm_v128_load(&x[8]);

    v128_t m0 = wasm_v128_load(&mu[0]);
    v128_t m1 = wasm_v128_load(&mu[4]);
    v128_t m2 = wasm_v128_load(&mu[8]);

    v128_t d0 = wasm_f32x4_sub(x0, m0);
    v128_t d1 = wasm_f32x4_sub(x1, m1);
    v128_t d2 = wasm_f32x4_sub(x2, m2);

    float total = 0.0f;
    for (int32_t r = 0; r < FCS_DIM; ++r) {
        v128_t row0 = wasm_v128_load(&linv[r][0]);
        v128_t row1 = wasm_v128_load(&linv[r][4]);
        v128_t row2 = wasm_v128_load(&linv[r][8]);

        v128_t acc = wasm_f32x4_mul(row0, d0);
        acc = wasm_f32x4_relaxed_madd(row1, d1, acc);
        acc = wasm_f32x4_relaxed_madd(row2, d2, acc);
        float u = hsum_f32x4(acc);
        total += u * u;
    }
    return total;
}

void gmm_init_kmeans_pp(GmmModel *m, const FcsDataset *ds) {
    memset(m, 0, sizeof(*m));
    float min_d2[FCS_N_EVENTS];

    // Seed 0: event 0
    memcpy(m->mu[0], &ds->data[0], sizeof(float) * FCS_DIM);
    for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
        const float *x = &ds->data[n * FCS_DIM];
        float s = 0.0f;
        for (int32_t d = 0; d < FCS_DIM; ++d) {
            float df = x[d] - m->mu[0][d];
            s += df * df;
        }
        min_d2[n] = s;
    }

    // Deterministic farthest-point seeding for remaining K-1 centroids
    for (int32_t k = 1; k < GMM_K; ++k) {
        int32_t best_n = 0;
        float best_d = -1.0f;
        for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
            if (min_d2[n] > best_d) {
                best_d = min_d2[n];
                best_n = n;
            }
        }
        memcpy(m->mu[k], &ds->data[best_n * FCS_DIM], sizeof(float) * FCS_DIM);
        for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
            const float *x = &ds->data[n * FCS_DIM];
            float s = 0.0f;
            for (int32_t d = 0; d < FCS_DIM; ++d) {
                float df = x[d] - m->mu[k][d];
                s += df * df;
            }
            if (s < min_d2[n]) min_d2[n] = s;
        }
    }

    for (int32_t k = 0; k < GMM_K; ++k) {
        m->pi[k] = 1.0f / (float)GMM_K;
        for (int32_t d = 0; d < FCS_DIM; ++d) {
            m->cov[k][d][d] = 0.65f;
        }
        cholesky_invert_precision(m->cov[k], m->linv[k], &m->log_det[k]);
    }
}

void gmm_fit_em(GmmModel *m, const FcsDataset *ds, int32_t max_iters) {
    const float log_2pi_d = (float)FCS_DIM * logf(6.28318530718f);
    double prev_ll = -1e30;

    for (int32_t iter = 0; iter < max_iters; ++iter) {
        double ll_sum = 0.0;
        float log_pi[GMM_K];
        for (int32_t k = 0; k < GMM_K; ++k) {
            float p = m->pi[k] < 1e-5f ? 1e-5f : m->pi[k];
            log_pi[k] = logf(p);
        }

        // E-step: compute log-posteriors using relaxed-SIMD Mahalanobis distance
        for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
            const float *x = &ds->data[n * FCS_DIM];
            float lp[GMM_K];
            float max_lp = -1e30f;

            for (int32_t k = 0; k < GMM_K; ++k) {
                float mahal2 = mahalanobis_relaxed_simd(x, m->mu[k], m->linv[k]);
                float val = log_pi[k] - 0.5f * (log_2pi_d + m->log_det[k] + mahal2);
                lp[k] = val;
                if (val > max_lp) max_lp = val;
            }

            float sum_exp = 0.0f;
            float *r_row = &m->resp[n * GMM_K];
            for (int32_t k = 0; k < GMM_K; ++k) {
                float w = expf(lp[k] - max_lp);
                r_row[k] = w;
                sum_exp += w;
            }
            float inv_sum = 1.0f / (sum_exp + 1e-12f);
            for (int32_t k = 0; k < GMM_K; ++k) {
                r_row[k] *= inv_sum;
            }
            ll_sum += (double)(max_lp + logf(sum_exp));
        }

        m->total_ll = ll_sum;
        m->em_iters = iter + 1;

        // M-step: update mixing weights, means, and covariance matrices (vectorized 4-wide)
        float nk[GMM_K];
        memset(nk, 0, sizeof(nk));
        memset(m->mu, 0, sizeof(m->mu));

        for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
            const float *r_row = &m->resp[n * GMM_K];
            v128_t x0 = wasm_v128_load(&ds->data[n * FCS_DIM + 0]);
            v128_t x1 = wasm_v128_load(&ds->data[n * FCS_DIM + 4]);
            v128_t x2 = wasm_v128_load(&ds->data[n * FCS_DIM + 8]);

            for (int32_t k = 0; k < GMM_K; ++k) {
                float r = r_row[k];
                if (r < 1e-6f) continue;
                nk[k] += r;
                v128_t vr = wasm_f32x4_splat(r);
                wasm_v128_store(&m->mu[k][0], wasm_f32x4_relaxed_madd(x0, vr, wasm_v128_load(&m->mu[k][0])));
                wasm_v128_store(&m->mu[k][4], wasm_f32x4_relaxed_madd(x1, vr, wasm_v128_load(&m->mu[k][4])));
                wasm_v128_store(&m->mu[k][8], wasm_f32x4_relaxed_madd(x2, vr, wasm_v128_load(&m->mu[k][8])));
            }
        }

        for (int32_t k = 0; k < GMM_K; ++k) {
            float denom = nk[k] > 1.0f ? nk[k] : 1.0f;
            m->pi[k] = nk[k] / (float)FCS_N_EVENTS;
            v128_t inv = wasm_f32x4_splat(1.0f / denom);
            wasm_v128_store(&m->mu[k][0], wasm_f32x4_mul(wasm_v128_load(&m->mu[k][0]), inv));
            wasm_v128_store(&m->mu[k][4], wasm_f32x4_mul(wasm_v128_load(&m->mu[k][4]), inv));
            wasm_v128_store(&m->mu[k][8], wasm_f32x4_mul(wasm_v128_load(&m->mu[k][8]), inv));
        }

        memset(m->cov, 0, sizeof(m->cov));
        for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
            const float *r_row = &m->resp[n * GMM_K];
            v128_t x0 = wasm_v128_load(&ds->data[n * FCS_DIM + 0]);
            v128_t x1 = wasm_v128_load(&ds->data[n * FCS_DIM + 4]);
            v128_t x2 = wasm_v128_load(&ds->data[n * FCS_DIM + 8]);

            for (int32_t k = 0; k < GMM_K; ++k) {
                float r = r_row[k];
                if (r < 1e-5f) continue;
                v128_t d0 = wasm_f32x4_sub(x0, wasm_v128_load(&m->mu[k][0]));
                v128_t d1 = wasm_f32x4_sub(x1, wasm_v128_load(&m->mu[k][4]));
                v128_t d2 = wasm_f32x4_sub(x2, wasm_v128_load(&m->mu[k][8]));

                float df[FCS_DIM];
                wasm_v128_store(&df[0], d0);
                wasm_v128_store(&df[4], d1);
                wasm_v128_store(&df[8], d2);

                for (int32_t i = 0; i < FCS_DIM; ++i) {
                    v128_t scale = wasm_f32x4_splat(r * df[i]);
                    wasm_v128_store(&m->cov[k][i][0], wasm_f32x4_relaxed_madd(d0, scale, wasm_v128_load(&m->cov[k][i][0])));
                    wasm_v128_store(&m->cov[k][i][4], wasm_f32x4_relaxed_madd(d1, scale, wasm_v128_load(&m->cov[k][i][4])));
                    wasm_v128_store(&m->cov[k][i][8], wasm_f32x4_relaxed_madd(d2, scale, wasm_v128_load(&m->cov[k][i][8])));
                }
            }
        }

        for (int32_t k = 0; k < GMM_K; ++k) {
            float inv = 1.0f / (nk[k] > 1.0f ? nk[k] : 1.0f);
            for (int32_t i = 0; i < FCS_DIM; ++i) {
                for (int32_t j = 0; j < FCS_DIM; ++j) {
                    m->cov[k][i][j] *= inv;
                }
                m->cov[k][i][i] += 0.025f; // Tikhonov regularization
            }
            cholesky_invert_precision(m->cov[k], m->linv[k], &m->log_det[k]);
        }

        if (iter > 3 && fabs(ll_sum - prev_ll) < 0.05) {
            break;
        }
        prev_ll = ll_sum;
    }
}

void gmm_assign_gates(GmmModel *m, const FcsDataset *ds) {
    memset(m->gate_counts, 0, sizeof(m->gate_counts));
    memset(m->gate_mfi, 0, sizeof(m->gate_mfi));

    for (int32_t n = 0; n < FCS_N_EVENTS; ++n) {
        const float *r_row = &m->resp[n * GMM_K];
        int32_t best_k = 0;
        float best_r = r_row[0];
        for (int32_t k = 1; k < GMM_K; ++k) {
            if (r_row[k] > best_r) {
                best_r = r_row[k];
                best_k = k;
            }
        }
        float mahal2 = mahalanobis_relaxed_simd(&ds->data[n * FCS_DIM], m->mu[best_k], m->linv[best_k]);
        // 99% chi2 threshold for 12 DoF is ~26.22; reject extreme outliers as ungated
        if (best_r >= 0.65f && mahal2 <= 28.0f) {
            m->assigned[n] = best_k;
            m->gate_counts[best_k]++;
            for (int32_t d = 0; d < FCS_DIM; ++d) {
                m->gate_mfi[best_k][d] += ds->data[n * FCS_DIM + d] * ds->chan_std[d] + ds->chan_mean[d];
            }
        } else {
            m->assigned[n] = GMM_K;
            m->gate_counts[GMM_K]++;
        }
    }

    for (int32_t k = 0; k < GMM_K; ++k) {
        if (m->gate_counts[k] > 0) {
            float inv = 1.0f / (float)m->gate_counts[k];
            for (int32_t d = 0; d < FCS_DIM; ++d) {
                m->gate_mfi[k][d] *= inv;
            }
        }
    }
}
