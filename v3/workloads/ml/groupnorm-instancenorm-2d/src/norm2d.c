#include "norm2d.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float hsum_f32x4(v128_t v) {
    float a0 = wasm_f32x4_extract_lane(v, 0);
    float a1 = wasm_f32x4_extract_lane(v, 1);
    float a2 = wasm_f32x4_extract_lane(v, 2);
    float a3 = wasm_f32x4_extract_lane(v, 3);
    return (a0 + a1) + (a2 + a3);
}

static void norm_group_tail(const TensorNCHW *in, TensorNCHW *out,
                            const float *gamma, const float *beta,
                            int32_t num_groups, float eps, bool apply_silu,
                            float *stats_out, int32_t n_idx, int32_t g_idx) {
    if (n_idx >= in->n) return;
    if (g_idx >= num_groups) {
        __attribute__((musttail))
        return norm_group_tail(in, out, gamma, beta, num_groups, eps, apply_silu,
                               stats_out, n_idx + 1, 0);
    }

    const int32_t c_per_g = in->c / num_groups;
    const int32_t hw = in->h * in->w;
    const int32_t c_start = g_idx * c_per_g;
    const int32_t group_elems = c_per_g * hw;
    const size_t batch_off = (size_t)n_idx * (size_t)(in->c * hw);

    // Pass 1: Mean across (c_per_g x H x W)
    v128_t sum_v = wasm_f32x4_splat(0.0f);
    for (int32_t dc = 0; dc < c_per_g; dc++) {
        const float *src = &in->data[batch_off + (size_t)(c_start + dc) * (size_t)hw];
        int32_t i = 0;
        for (; i + 4 <= hw; i += 4) {
            sum_v = wasm_f32x4_add(sum_v, wasm_v128_load(&src[i]));
        }
        float tail = 0.0f;
        for (; i < hw; i++) tail += src[i];
        sum_v = wasm_f32x4_replace_lane(sum_v, 0, wasm_f32x4_extract_lane(sum_v, 0) + tail);
    }
    float mean = hsum_f32x4(sum_v) / (float)group_elems;

    // Pass 2: Centered variance using relaxed FMA
    v128_t v_mean = wasm_f32x4_splat(mean);
    v128_t var_v = wasm_f32x4_splat(0.0f);
    for (int32_t dc = 0; dc < c_per_g; dc++) {
        const float *src = &in->data[batch_off + (size_t)(c_start + dc) * (size_t)hw];
        int32_t i = 0;
        for (; i + 4 <= hw; i += 4) {
            v128_t d = wasm_f32x4_sub(wasm_v128_load(&src[i]), v_mean);
            var_v = wasm_f32x4_relaxed_madd(d, d, var_v);
        }
        float tail = 0.0f;
        for (; i < hw; i++) {
            float d = src[i] - mean;
            tail += d * d;
        }
        var_v = wasm_f32x4_replace_lane(var_v, 0, wasm_f32x4_extract_lane(var_v, 0) + tail);
    }
    float var = hsum_f32x4(var_v) / (float)group_elems;
    float inv_std = 1.0f / sqrtf(var + eps);

    if (stats_out) {
        size_t sidx = ((size_t)n_idx * (size_t)num_groups + (size_t)g_idx) * 2u;
        stats_out[sidx + 0] = mean;
        stats_out[sidx + 1] = inv_std;
    }

    // Pass 3: Affine normalize (x * (gamma * inv_std) + (beta - mean * gamma * inv_std))
    for (int32_t dc = 0; dc < c_per_g; dc++) {
        int32_t ch = c_start + dc;
        float eff_scale = gamma[ch] * inv_std;
        float eff_bias = beta[ch] - mean * eff_scale;
        v128_t vs = wasm_f32x4_splat(eff_scale);
        v128_t vb = wasm_f32x4_splat(eff_bias);

        const float *src = &in->data[batch_off + (size_t)ch * (size_t)hw];
        float *dst = &out->data[batch_off + (size_t)ch * (size_t)hw];

        int32_t i = 0;
        for (; i + 4 <= hw; i += 4) {
            v128_t vx = wasm_v128_load(&src[i]);
            v128_t vy = wasm_f32x4_relaxed_madd(vx, vs, vb);
            wasm_v128_store(&dst[i], vy);
        }
        for (; i < hw; i++) {
            dst[i] = src[i] * eff_scale + eff_bias;
        }
        if (apply_silu) {
            for (int32_t p = 0; p < hw; p++) {
                float y = dst[p];
                float sig = 1.0f / (1.0f + expf(-y));
                dst[p] = y * sig;
            }
        }
    }

    __attribute__((musttail))
    return norm_group_tail(in, out, gamma, beta, num_groups, eps, apply_silu,
                           stats_out, n_idx, g_idx + 1);
}

void norm2d_groupnorm_silu(const TensorNCHW *in, TensorNCHW *out,
                           const float *gamma, const float *beta,
                           int32_t num_groups, float eps, bool apply_silu,
                           float *stats_out) {
    norm_group_tail(in, out, gamma, beta, num_groups, eps, apply_silu, stats_out, 0, 0);
}
