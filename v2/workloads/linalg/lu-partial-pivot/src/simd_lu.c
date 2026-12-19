#include <wasm_simd128.h>

void simd_lu_elim_row(double *rowI, const double *rowK, double mult, int startCol, int n) {
    v128_t vm = wasm_f64x2_splat(mult);
    int j = startCol;
    for (; j + 1 < n; j += 2) {
        v128_t vi = wasm_v128_load(rowI + j);
        v128_t vk = wasm_v128_load(rowK + j);
        wasm_v128_store(rowI + j, wasm_f64x2_sub(vi, wasm_f64x2_mul(vm, vk)));
    }
    if (j < n) {
        rowI[j] -= mult * rowK[j];
    }
}

double simd_dot_row(const double *a, const double *b, int n) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int j = 0;
    for (; j + 1 < n; j += 2) {
        v128_t va = wasm_v128_load(a + j);
        v128_t vb = wasm_v128_load(b + j);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vb));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (j < n) {
        sum += a[j] * b[j];
    }
    return sum;
}
