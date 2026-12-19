#include <stdint.h>
#include <wasm_simd128.h>

float obmc_sad8x8_simd(const float *a, int32_t stride_a, const float *b, int32_t stride_b) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int y = 0; y < 8; y++) {
        const float *pa = a + y * stride_a;
        const float *pb = b + y * stride_b;
        v128_t a0 = wasm_v128_load(pa);
        v128_t b0 = wasm_v128_load(pb);
        v128_t a1 = wasm_v128_load(pa + 4);
        v128_t b1 = wasm_v128_load(pb + 4);
        acc = wasm_f32x4_add(acc, wasm_f32x4_abs(wasm_f32x4_sub(a0, b0)));
        acc = wasm_f32x4_add(acc, wasm_f32x4_abs(wasm_f32x4_sub(a1, b1)));
    }
    return wasm_f32x4_extract_lane(acc, 0)
         + wasm_f32x4_extract_lane(acc, 1)
         + wasm_f32x4_extract_lane(acc, 2)
         + wasm_f32x4_extract_lane(acc, 3);
}

void obmc_accum_patch_simd(const float *patch, const float *win,
                           float *acc_num, float *acc_den, int32_t len) {
    for (int32_t i = 0; i < len; i += 4) {
        v128_t p = wasm_v128_load(patch + i);
        v128_t w = wasm_v128_load(win + i);
        v128_t num = wasm_v128_load(acc_num + i);
        v128_t den = wasm_v128_load(acc_den + i);
        num = wasm_f32x4_relaxed_madd(p, w, num);
        den = wasm_f32x4_add(den, w);
        wasm_v128_store(acc_num + i, num);
        wasm_v128_store(acc_den + i, den);
    }
}
