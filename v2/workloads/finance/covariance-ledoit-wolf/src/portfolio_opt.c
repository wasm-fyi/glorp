#include "lw_shrink.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

int lw_solve_gmv_portfolio(const LedoitWolfState *st, double *out_weights, double *out_port_var) {
    const size_t N = st->N;
    double *L = (double *)glorp_calloc(N * N, sizeof(double));
    double *y = (double *)glorp_malloc(N * sizeof(double));
    double *z = (double *)glorp_malloc(N * sizeof(double));

    /* Cholesky factorization: Sigma_hat = L L^T */
    for (size_t i = 0; i < N; i++) {
        for (size_t j = 0; j <= i; j++) {
            double sum = st->shrunk_cov[i * N + j];
            for (size_t k = 0; k < j; k++) {
                sum -= L[i * N + k] * L[j * N + k];
            }
            if (i == j) {
                if (sum <= 1e-18) return -1;
                L[i * N + j] = sqrt(sum);
            } else {
                L[i * N + j] = sum / L[j * N + j];
            }
        }
    }

    /* Forward solve L y = 1 */
    for (size_t i = 0; i < N; i++) {
        double sum = 1.0;
        for (size_t k = 0; k < i; k++) {
            sum -= L[i * N + k] * y[k];
        }
        y[i] = sum / L[i * N + i];
    }

    /* Backward solve L^T z = y */
    for (size_t ii = N; ii > 0; ii--) {
        size_t i = ii - 1;
        double sum = y[i];
        for (size_t k = i + 1; k < N; k++) {
            sum -= L[k * N + i] * z[k];
        }
        z[i] = sum / L[i * N + i];
    }

    double sum_z = 0.0;
    for (size_t i = 0; i < N; i++) sum_z += z[i];
    if (fabs(sum_z) < 1e-18) return -2;

    double inv_sum = 1.0 / sum_z;
    for (size_t i = 0; i < N; i++) out_weights[i] = z[i] * inv_sum;

    /* Portfolio variance w^T Sigma_hat w */
    double pvar = 0.0;
    for (size_t i = 0; i < N; i++) {
        double row_dot = 0.0;
        for (size_t j = 0; j < N; j++) {
            row_dot += st->shrunk_cov[i * N + j] * out_weights[j];
        }
        pvar += out_weights[i] * row_dot;
    }
    *out_port_var = pvar;
    return 0;
}

uint64_t lw_quantize_and_hash(const LedoitWolfState *st, const double *weights, double port_var, uint64_t seed) {
    const size_t N = st->N;
    int32_t *q_buf = (int32_t *)glorp_malloc((N + 16u) * sizeof(int32_t));

    /* Quantize weights & diagonal shrinkage via nontrapping saturating f32x4->i32x4 */
    size_t idx = 0;
    for (size_t i = 0; i < N; i += 4) {
        v128_t wv = wasm_f32x4_make(
            (float)(weights[i] * 1e6),
            (float)(weights[i + 1] * 1e6),
            (float)(weights[i + 2] * 1e6),
            (float)(weights[i + 3] * 1e6)
        );
        v128_t qi = wasm_i32x4_trunc_sat_f32x4(wv);
        wasm_v128_store(&q_buf[idx], qi);
        idx += 4;
    }

    q_buf[idx++] = (int32_t)(st->delta * 1e7);
    q_buf[idx++] = (int32_t)(st->r_bar * 1e7);
    q_buf[idx++] = (int32_t)(port_var * 1e9);

    uint64_t h = (uint64_t)XXH64(q_buf, idx * sizeof(int32_t), seed);
    /* Also fold key covariance diagonals */
    for (size_t i = 0; i < N; i += 4) {
        int64_t d = (int64_t)(st->shrunk_cov[i * N + i] * 1e9);
        h = glorp_fnv1a64_u64(h, (uint64_t)d);
    }
    return h;
}
