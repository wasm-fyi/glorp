#include "metric.h"
#include <wasm_simd128.h>
#include <math.h>

float metric_dist_simd(const float *a, const float *b) {
    v128_t d0 = wasm_f32x4_sub(wasm_v128_load(a), wasm_v128_load(b));
    v128_t d1 = wasm_f32x4_sub(wasm_v128_load(a + 4), wasm_v128_load(b + 4));
    v128_t d2 = wasm_f32x4_sub(wasm_v128_load(a + 8), wasm_v128_load(b + 8));

    v128_t sum = wasm_f32x4_add(
        wasm_f32x4_add(wasm_f32x4_mul(d0, d0), wasm_f32x4_mul(d1, d1)),
        wasm_f32x4_mul(d2, d2)
    );
    v128_t shuf1 = wasm_i32x4_shuffle(sum, sum, 2, 3, 0, 1);
    sum = wasm_f32x4_add(sum, shuf1);
    v128_t shuf2 = wasm_i32x4_shuffle(sum, sum, 1, 0, 3, 2);
    sum = wasm_f32x4_add(sum, shuf2);
    return sqrtf(wasm_f32x4_extract_lane(sum, 0));
}
