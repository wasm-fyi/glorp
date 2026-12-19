#include "dns_simd.h"
#include <wasm_simd128.h>

double exp(double x);

double sqrt(double x) {
    if (x <= 0.0) return 0.0;
    return wasm_f64x2_extract_lane(wasm_f64x2_sqrt(wasm_f64x2_splat(x)), 0);
}

/* Diebold-Li Dynamic Nelson-Siegel factor loadings:
 *   H[m, 0] = 1.0  (Level)
 *   H[m, 1] = (1 - exp(-lambda * tau)) / (lambda * tau)  (Slope)
 *   H[m, 2] = H[m, 1] - exp(-lambda * tau)  (Curvature)
 * Stored as n_mat rows of 4 doubles (padded for SIMD128 f64x2 alignment). */
void dns_compute_loadings(const double *taus, double lambda, double *H_out, int n_mat) {
    for (int m = 0; m < n_mat; m++) {
        double lt = lambda * taus[m];
        double e = exp(-lt);
        double slope = (lt > 1e-8) ? ((1.0 - e) / lt) : (1.0 - 0.5 * lt);
        double curv = slope - e;
        H_out[m * 4 + 0] = 1.0;
        H_out[m * 4 + 1] = slope;
        H_out[m * 4 + 2] = curv;
        H_out[m * 4 + 3] = 0.0;
    }
}

/* Vectorized 2-lane f64x2 prediction & innovation v = y_obs - H * x */
void dns_predict_yields_simd(const double *H, const double *x3, const double *y_obs,
                             double *y_pred, double *innov, int n_mat) {
    v128_t x01 = wasm_v128_load(x3);
    v128_t x2z = wasm_f64x2_make(x3[2], 0.0);

    for (int m = 0; m < n_mat; m++) {
        const double *row = H + m * 4;
        v128_t h01 = wasm_v128_load(row);
        v128_t h23 = wasm_v128_load(row + 2);
        v128_t p01 = wasm_f64x2_mul(h01, x01);
        v128_t p23 = wasm_f64x2_mul(h23, x2z);
        v128_t sum = wasm_f64x2_add(p01, p23);
        double pred = wasm_f64x2_extract_lane(sum, 0) + wasm_f64x2_extract_lane(sum, 1);
        y_pred[m] = pred;
        innov[m] = y_obs[m] - pred;
    }
}

/* Vectorized 2-lane f64x2 innovation covariance S = H * P * H^T + R_diag */
void dns_build_innov_cov_simd(const double *H, const double *P3x3, const double *R_diag,
                              double *S_out, int n_mat) {
    /* First compute HP[m][0..3] = H[m] * P (12 x 4) */
    double HP[16 * 4];
    for (int m = 0; m < n_mat; m++) {
        double h0 = H[m * 4 + 0];
        double h1 = H[m * 4 + 1];
        double h2 = H[m * 4 + 2];
        for (int c = 0; c < 3; c++) {
            HP[m * 4 + c] = h0 * P3x3[0 * 4 + c] + h1 * P3x3[1 * 4 + c] + h2 * P3x3[2 * 4 + c];
        }
        HP[m * 4 + 3] = 0.0;
    }

    for (int i = 0; i < n_mat; i++) {
        v128_t hp01 = wasm_v128_load(&HP[i * 4]);
        v128_t hp23 = wasm_v128_load(&HP[i * 4 + 2]);
        for (int j = i; j < n_mat; j++) {
            v128_t hj01 = wasm_v128_load(&H[j * 4]);
            v128_t hj23 = wasm_v128_load(&H[j * 4 + 2]);
            v128_t d01 = wasm_f64x2_mul(hp01, hj01);
            v128_t d23 = wasm_f64x2_mul(hp23, hj23);
            v128_t acc = wasm_f64x2_add(d01, d23);
            double val = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            if (i == j) val += R_diag[i];
            S_out[i * n_mat + j] = val;
            S_out[j * n_mat + i] = val;
        }
    }
}

/* Exercises nontrapping-fptoint (trunc_sat) */
int64_t dns_quantize_sat_i64(double x, double scale) {
    double v = x * scale;
    if (v > 9.0e18) v = 9.0e18;
    if (v < -9.0e18) v = -9.0e18;
    return (int64_t)v;
}
