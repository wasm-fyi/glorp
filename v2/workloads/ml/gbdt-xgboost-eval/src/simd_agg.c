#include "simd_agg.h"
#include <math.h>
#include <wasm_simd128.h>

void xgb_simd_softmax4_batch(const float *margins, float *probs, int num_samples, float base_score) {
    v128_t v_base = wasm_f32x4_splat(base_score);
    for (int i = 0; i < num_samples; i++) {
        v128_t m = wasm_f32x4_add(wasm_v128_load(margins + i * 4), v_base);
        /* Horizontal max across 4 class logits */
        v128_t m_shuf1 = wasm_i32x4_shuffle(m, m, 2, 3, 0, 1);
        v128_t max1 = wasm_f32x4_pmax(m, m_shuf1);
        v128_t m_shuf2 = wasm_i32x4_shuffle(max1, max1, 1, 0, 3, 2);
        v128_t vmax = wasm_f32x4_pmax(max1, m_shuf2);

        v128_t shifted = wasm_f32x4_sub(m, vmax);
        float e0 = expf(wasm_f32x4_extract_lane(shifted, 0));
        float e1 = expf(wasm_f32x4_extract_lane(shifted, 1));
        float e2 = expf(wasm_f32x4_extract_lane(shifted, 2));
        float e3 = expf(wasm_f32x4_extract_lane(shifted, 3));

        v128_t ve = wasm_f32x4_make(e0, e1, e2, e3);
        float inv_sum = 1.0f / (e0 + e1 + e2 + e3);
        v128_t vinv = wasm_f32x4_splat(inv_sum);
        wasm_v128_store(probs + i * 4, wasm_f32x4_mul(ve, vinv));
    }
}

void xgb_simd_logistic_batch(const float *margins4, float *probs, int num_samples, float base_score) {
    v128_t v_w = wasm_f32x4_make(1.0f, 0.5f, -0.5f, -1.0f);
    for (int i = 0; i < num_samples; i++) {
        v128_t m = wasm_v128_load(margins4 + i * 4);
        v128_t p = wasm_f32x4_mul(m, v_w);
        float z = base_score
            + wasm_f32x4_extract_lane(p, 0)
            + wasm_f32x4_extract_lane(p, 1)
            + wasm_f32x4_extract_lane(p, 2)
            + wasm_f32x4_extract_lane(p, 3);
        probs[i] = 1.0f / (1.0f + expf(-z));
    }
}
