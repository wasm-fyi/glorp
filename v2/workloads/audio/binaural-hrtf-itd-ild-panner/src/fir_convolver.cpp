#include "fir_convolver.hpp"

#include <string.h>
#include <wasm_simd128.h>

namespace glorp_binaural {

namespace {

inline float hsum_f32x4(v128_t v) {
    const v128_t shuf = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    const v128_t sum1 = wasm_f32x4_add(v, shuf);
    const v128_t shuf2 = wasm_i32x4_shuffle(sum1, sum1, 1, 0, 3, 2);
    const v128_t sum2 = wasm_f32x4_add(sum1, shuf2);
    return wasm_f32x4_extract_lane(sum2, 0);
}

}  // namespace

CrossfadeHrirConvolver::CrossfadeHrirConvolver() : has_prev_(false) {
    reset();
}

void CrossfadeHrirConvolver::reset() {
    memset(h_prev_rev_, 0, sizeof(h_prev_rev_));
    memset(h_curr_rev_, 0, sizeof(h_curr_rev_));
    memset(history_, 0, sizeof(history_));
    has_prev_ = false;
}

void CrossfadeHrirConvolver::set_target_hrir(const float *hrir_128) {
    if (has_prev_) {
        memcpy(h_prev_rev_, h_curr_rev_, sizeof(h_curr_rev_));
    }
    for (int k = 0; k < HRIR_TAPS; ++k) {
        h_curr_rev_[k] = hrir_128[HRIR_TAPS - 1 - k];
    }
    if (!has_prev_) {
        memcpy(h_prev_rev_, h_curr_rev_, sizeof(h_curr_rev_));
        has_prev_ = true;
    }
}

void CrossfadeHrirConvolver::process_accumulate(const float *in_block, float *out_bus,
                                                float gain) {
    // Append new BLOCK_SIZE samples after the HRIR_TAPS - 1 history tail
    // Index [HRIR_TAPS - 1 + s] corresponds to sample x[s];
    // dot(history[s .. s + HRIR_TAPS - 1], h_rev[0 .. HRIR_TAPS - 1])
    // equals sum_{k=0}^{127} h[k] * x[s - k].
    memcpy(&history_[HRIR_TAPS - 1], in_block, BLOCK_SIZE * sizeof(float));

    const float inv_block = 1.0f / static_cast<float>(BLOCK_SIZE);

    for (int s = 0; s < BLOCK_SIZE; ++s) {
        const float *xptr = &history_[s];

        v128_t acc_prev0 = wasm_f32x4_splat(0.0f);
        v128_t acc_prev1 = wasm_f32x4_splat(0.0f);
        v128_t acc_curr0 = wasm_f32x4_splat(0.0f);
        v128_t acc_curr1 = wasm_f32x4_splat(0.0f);

        // Unrolled 8 taps per iteration across all 128 HRIR taps
        for (int k = 0; k < HRIR_TAPS; k += 8) {
            const v128_t x0 = wasm_v128_load(xptr + k);
            const v128_t x1 = wasm_v128_load(xptr + k + 4);

            const v128_t hp0 = wasm_v128_load(&h_prev_rev_[k]);
            const v128_t hp1 = wasm_v128_load(&h_prev_rev_[k + 4]);
            const v128_t hc0 = wasm_v128_load(&h_curr_rev_[k]);
            const v128_t hc1 = wasm_v128_load(&h_curr_rev_[k + 4]);

            acc_prev0 = wasm_f32x4_add(acc_prev0, wasm_f32x4_mul(x0, hp0));
            acc_prev1 = wasm_f32x4_add(acc_prev1, wasm_f32x4_mul(x1, hp1));
            acc_curr0 = wasm_f32x4_add(acc_curr0, wasm_f32x4_mul(x0, hc0));
            acc_curr1 = wasm_f32x4_add(acc_curr1, wasm_f32x4_mul(x1, hc1));
        }

        const float y_prev = hsum_f32x4(wasm_f32x4_add(acc_prev0, acc_prev1));
        const float y_curr = hsum_f32x4(wasm_f32x4_add(acc_curr0, acc_curr1));

        // Smooth linear crossfade across the 64-sample hop
        const float fade = static_cast<float>(s + 1) * inv_block;
        const float sample = y_prev + fade * (y_curr - y_prev);
        out_bus[s] += sample * gain;
    }

    // Shift tail history for the next hop (uses bulk-memory memmove/memory.copy)
    memmove(history_, &history_[BLOCK_SIZE], (HRIR_TAPS - 1) * sizeof(float));
}

}  // namespace glorp_binaural
