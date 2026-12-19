#include <math.h>
#include <wasm_simd128.h>

/* y = A * x where A is (rows x cols) row-major double matrix */
void simd_dgemv(const double *A, const double *x, double *y, int rows, int cols) {
    for (int r = 0; r < rows; r++) {
        const double *row = A + r * cols;
        v128_t acc = wasm_f64x2_splat(0.0);
        int c = 0;
        for (; c + 1 < cols; c += 2) {
            v128_t va = wasm_v128_load(row + c);
            v128_t vx = wasm_v128_load(x + c);
            acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vx));
        }
        double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
        for (; c < cols; c++) {
            sum += row[c] * x[c];
        }
        y[r] = sum;
    }
}

/* y = A^T * x where A is (rows x cols) row-major double matrix */
void simd_dgemv_t(const double *A, const double *x, double *y, int rows, int cols) {
    for (int c = 0; c < cols; c++) {
        y[c] = 0.0;
    }
    for (int r = 0; r < rows; r++) {
        const double *row = A + r * cols;
        v128_t vx = wasm_f64x2_splat(x[r]);
        int c = 0;
        for (; c + 1 < cols; c += 2) {
            v128_t vy = wasm_v128_load(y + c);
            v128_t va = wasm_v128_load(row + c);
            wasm_v128_store(y + c, wasm_f64x2_add(vy, wasm_f64x2_mul(vx, va)));
        }
        for (; c < cols; c++) {
            y[c] += x[r] * row[c];
        }
    }
}

double simd_l2_norm(const double *v, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vv = wasm_v128_load(v + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(vv, vv));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; i++) {
        sum += v[i] * v[i];
    }
    return sqrt(sum);
}

void simd_scale_vec(double *v, double alpha, int n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vv = wasm_v128_load(v + i);
        wasm_v128_store(v + i, wasm_f64x2_mul(vv, va));
    }
    for (; i < n; i++) {
        v[i] *= alpha;
    }
}
