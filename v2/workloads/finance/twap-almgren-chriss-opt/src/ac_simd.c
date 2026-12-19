#include "ac_simd.h"
#include <wasm_simd128.h>

double ac_sum_sq_f64x2(const double *arr, int32_t count) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < count; i += 2) {
        v128_t v = wasm_v128_load(&arr[i]);
        acc = wasm_f64x2_add(acc, wasm_f64x2_mul(v, v));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < count) {
        sum += arr[i] * arr[i];
    }
    return sum;
}

int32_t ac_quantize_shares_sat(double shares) {
    double rounded = shares >= 0.0 ? (shares + 0.5) : (shares - 0.5);
    return (int32_t)rounded;
}
