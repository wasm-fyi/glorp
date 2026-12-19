#include <wasm_simd128.h>
#include <stdint.h>

double simd_dot_f64(const double *a, const double *b, int32_t n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) {
        sum += a[i] * b[i];
    }
    return sum;
}

void simd_axpy_f64(double *y, double alpha, const double *x, int32_t n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vy = wasm_v128_load(y + i);
        v128_t vx = wasm_v128_load(x + i);
        wasm_v128_store(y + i, wasm_f64x2_add(vy, wasm_f64x2_mul(va, vx)));
    }
    if (i < n) {
        y[i] += alpha * x[i];
    }
}

void simd_scale_f64(double *x, double scale, int32_t n) {
    v128_t vs = wasm_f64x2_splat(scale);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        wasm_v128_store(x + i, wasm_f64x2_mul(vx, vs));
    }
    if (i < n) {
        x[i] *= scale;
    }
}

void simd_csr_spmv_f64(
    const int32_t *row_ptr,
    const int32_t *col_idx,
    const double *vals,
    const double *x,
    double *y,
    int32_t n
) {
    for (int32_t r = 0; r < n; r++) {
        int32_t start = row_ptr[r];
        int32_t end = row_ptr[r + 1];
        double sum = 0.0;
        for (int32_t e = start; e < end; e++) {
            sum += vals[e] * x[col_idx[e]];
        }
        y[r] = sum;
    }
}
