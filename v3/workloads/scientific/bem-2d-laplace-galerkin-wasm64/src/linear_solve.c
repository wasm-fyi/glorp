#include "bem2d.h"
#include <math.h>
#include <wasm_simd128.h>

bool bem_solve_lu_simd(int n, double *A, double *b, double *x) {
    for (int k = 0; k < n; k++) {
        // Partial pivoting
        int piv = k;
        double max_val = fabs(A[k * n + k]);
        for (int i = k + 1; i < n; i++) {
            double v = fabs(A[i * n + k]);
            if (v > max_val) {
                max_val = v;
                piv = i;
            }
        }
        if (max_val < 1e-13) return false;

        if (piv != k) {
            for (int j = k; j < n; j++) {
                double tmp = A[k * n + j];
                A[k * n + j] = A[piv * n + j];
                A[piv * n + j] = tmp;
            }
            double tb = b[k];
            b[k] = b[piv];
            b[piv] = tb;
        }

        double inv_piv = 1.0 / A[k * n + k];
        const double *row_k = &A[k * n];

        for (int i = k + 1; i < n; i++) {
            double factor = A[i * n + k] * inv_piv;
            A[i * n + k] = factor;
            b[i] -= factor * b[k];

            double *row_i = &A[i * n];
            v128_t vf = wasm_f64x2_splat(factor);
            int j = k + 1;
            for (; j + 1 < n; j += 2) {
                v128_t vai = wasm_v128_load(&row_i[j]);
                v128_t vak = wasm_v128_load(&row_k[j]);
                wasm_v128_store(&row_i[j], wasm_f64x2_sub(vai, wasm_f64x2_mul(vf, vak)));
            }
            for (; j < n; j++) {
                row_i[j] -= factor * row_k[j];
            }
        }
    }

    // Back-substitution
    for (int i = n - 1; i >= 0; i--) {
        double sum = b[i];
        const double *row_i = &A[i * n];
        v128_t acc = wasm_f64x2_splat(0.0);
        int j = i + 1;
        for (; j + 1 < n; j += 2) {
            v128_t va = wasm_v128_load(&row_i[j]);
            v128_t vx = wasm_v128_load(&x[j]);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vx));
        }
        sum -= wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        for (; j < n; j++) {
            sum -= row_i[j] * x[j];
        }
        x[i] = sum / row_i[i];
    }
    return true;
}
