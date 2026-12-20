#include "tps.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

namespace tps {

bool lu_solve_simd(double *A, double *b, double *x, int32_t dim, int32_t stride) {
    for (int32_t k = 0; k < dim; k++) {
        /* Partial pivoting */
        int32_t piv = k;
        double max_val = fabs(A[(size_t)k * stride + k]);
        for (int32_t i = k + 1; i < dim; i++) {
            double v = fabs(A[(size_t)i * stride + k]);
            if (v > max_val) {
                max_val = v;
                piv = i;
            }
        }
        if (max_val < 1e-14) {
            return false;
        }
        if (piv != k) {
            double *rk = &A[(size_t)k * stride];
            double *rp = &A[(size_t)piv * stride];
            for (int32_t j = 0; j + 1 < stride; j += 2) {
                v128_t vk = wasm_v128_load(&rk[j]);
                v128_t vp = wasm_v128_load(&rp[j]);
                wasm_v128_store(&rk[j], vp);
                wasm_v128_store(&rp[j], vk);
            }
            double tb = b[k];
            b[k] = b[piv];
            b[piv] = tb;
        }

        double inv_diag = 1.0 / A[(size_t)k * stride + k];
        const double *row_k = &A[(size_t)k * stride];
        double bk = b[k];

        for (int32_t i = k + 1; i < dim; i++) {
            double *row_i = &A[(size_t)i * stride];
            double factor = row_i[k] * inv_diag;
            if (factor == 0.0) continue;
            row_i[k] = 0.0;
            b[i] -= factor * bk;

            v128_t vf = wasm_f64x2_splat(factor);
            int32_t j = k + 1;
            if ((j & 1) != 0 && j < dim) {
                row_i[j] -= factor * row_k[j];
                j++;
            }
            for (; j + 1 < dim; j += 2) {
                v128_t vi = wasm_v128_load(&row_i[j]);
                v128_t vk = wasm_v128_load(&row_k[j]);
                wasm_v128_store(&row_i[j], wasm_f64x2_sub(vi, wasm_f64x2_mul(vf, vk)));
            }
            if (j < dim) {
                row_i[j] -= factor * row_k[j];
            }
        }
    }

    /* Back substitution */
    for (int32_t i = dim - 1; i >= 0; i--) {
        const double *row_i = &A[(size_t)i * stride];
        double sum = b[i];
        int32_t j = i + 1;
        if ((j & 1) != 0 && j < dim) {
            sum -= row_i[j] * x[j];
            j++;
        }
        v128_t vacc = wasm_f64x2_splat(0.0);
        for (; j + 1 < dim; j += 2) {
            v128_t vr = wasm_v128_load(&row_i[j]);
            v128_t vx = wasm_v128_load(&x[j]);
            vacc = wasm_f64x2_add(vacc, wasm_f64x2_mul(vr, vx));
        }
        sum -= wasm_f64x2_extract_lane(vacc, 0) + wasm_f64x2_extract_lane(vacc, 1);
        if (j < dim) {
            sum -= row_i[j] * x[j];
        }
        x[i] = sum / row_i[i];
    }
    return true;
}

double verify_residual_inf(const double *A_orig, const double *x, const double *b_orig, int32_t dim, int32_t stride) {
    double max_err = 0.0;
    for (int32_t i = 0; i < dim; i++) {
        const double *row = &A_orig[(size_t)i * stride];
        v128_t vacc = wasm_f64x2_splat(0.0);
        int32_t j = 0;
        for (; j + 1 < dim; j += 2) {
            v128_t vr = wasm_v128_load(&row[j]);
            v128_t vx = wasm_v128_load(&x[j]);
            vacc = wasm_f64x2_add(vacc, wasm_f64x2_mul(vr, vx));
        }
        double sum = wasm_f64x2_extract_lane(vacc, 0) + wasm_f64x2_extract_lane(vacc, 1);
        if (j < dim) sum += row[j] * x[j];
        double err = fabs(sum - b_orig[i]);
        if (err > max_err) max_err = err;
    }
    return max_err;
}

} // namespace tps
