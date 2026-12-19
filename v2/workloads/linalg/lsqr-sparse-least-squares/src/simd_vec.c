#include <wasm_simd128.h>

double simd_dot_f64(const double *a, const double *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int i = 0;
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

void simd_axpy_f64(double alpha, const double *x, double *y, int n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        v128_t vy = wasm_v128_load(y + i);
        wasm_v128_store(y + i, wasm_f64x2_add(vy, wasm_f64x2_mul(va, vx)));
    }
    if (i < n) {
        y[i] += alpha * x[i];
    }
}

void simd_scale_f64(double alpha, double *x, int n) {
    v128_t va = wasm_f64x2_splat(alpha);
    int i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vx = wasm_v128_load(x + i);
        wasm_v128_store(x + i, wasm_f64x2_mul(va, vx));
    }
    if (i < n) {
        x[i] *= alpha;
    }
}
