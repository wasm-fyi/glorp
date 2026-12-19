#include "gmm.hpp"
#include <math.h>
#include <wasm_simd128.h>

bool cholesky_decompose(const double *A, double *L, int32_t D, double reg_eps, double *out_log_det) {
    for (int32_t i = 0; i < D * D; i++) {
        L[i] = 0.0;
    }
    double ldet = 0.0;
    for (int32_t i = 0; i < D; i++) {
        for (int32_t j = 0; j <= i; j++) {
            double sum = A[i * D + j];
            if (i == j) sum += reg_eps;
            for (int32_t k = 0; k < j; k++) {
                sum -= L[i * D + k] * L[j * D + k];
            }
            if (i == j) {
                if (sum <= 1e-15) {
                    return false;
                }
                double diag = sqrt(sum);
                L[i * D + i] = diag;
                ldet += 2.0 * log(diag);
            } else {
                L[i * D + j] = sum / L[j * D + j];
            }
        }
    }
    *out_log_det = ldet;
    return true;
}

double mahalanobis_sq(const double *x, const double *mu, const double *L, int32_t D, double *z) {
    for (int32_t i = 0; i < D; i++) {
        double rhs = x[i] - mu[i];
        const double *row = &L[i * D];
        int32_t j = 0;
        v128_t acc_v = wasm_f64x2_splat(0.0);
        for (; j + 2 <= i; j += 2) {
            v128_t lv = wasm_v128_load(&row[j]);
            v128_t zv = wasm_v128_load(&z[j]);
            acc_v = wasm_f64x2_relaxed_madd(lv, zv, acc_v);
        }
        double sum = wasm_f64x2_extract_lane(acc_v, 0) + wasm_f64x2_extract_lane(acc_v, 1);
        for (; j < i; j++) {
            sum += row[j] * z[j];
        }
        z[i] = (rhs - sum) / row[i];
    }

    int32_t i = 0;
    v128_t sq_v = wasm_f64x2_splat(0.0);
    for (; i + 2 <= D; i += 2) {
        v128_t zv = wasm_v128_load(&z[i]);
        sq_v = wasm_f64x2_relaxed_madd(zv, zv, sq_v);
    }
    double m2 = wasm_f64x2_extract_lane(sq_v, 0) + wasm_f64x2_extract_lane(sq_v, 1);
    for (; i < D; i++) {
        m2 += z[i] * z[i];
    }
    return m2;
}

double log_sum_exp(const double *vals, int32_t K) {
    double m = vals[0];
    for (int32_t k = 1; k < K; k++) {
        if (vals[k] > m) m = vals[k];
    }
    double sum = 0.0;
    for (int32_t k = 0; k < K; k++) {
        double d = vals[k] - m;
        if (d > -60.0) {
            sum += exp(d);
        }
    }
    return m + log(sum);
}

void accum_weighted_outer(double *cov_k, const double *diff, double gamma, int32_t D) {
    for (int32_t i = 0; i < D; i++) {
        double gd = gamma * diff[i];
        v128_t gd_v = wasm_f64x2_splat(gd);
        double *row = &cov_k[i * D];
        int32_t j = 0;
        for (; j + 2 <= D; j += 2) {
            v128_t dv = wasm_v128_load(&diff[j]);
            v128_t cv = wasm_v128_load(&row[j]);
            wasm_v128_store(&row[j], wasm_f64x2_relaxed_madd(gd_v, dv, cv));
        }
        for (; j < D; j++) {
            row[j] += gd * diff[j];
        }
    }
}
