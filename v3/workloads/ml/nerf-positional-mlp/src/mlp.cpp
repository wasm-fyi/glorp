#include "nerf.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static void init_layer(float *w, float *b, int32_t rows, int32_t cols, float scale, uint64_t *rng) {
    for (int32_t r = 0; r < rows; r++) {
        b[r] = 0.02f * sinf(0.17f * (float)(r + 1));
        for (int32_t c = 0; c < cols; c++) {
            float u = (float)((glorp_splitmix64(rng) >> 40) & 0xFFFFu) / 65535.0f - 0.5f;
            w[r * cols + c] = u * 2.0f * scale;
        }
    }
}

void nerf_init_mlp(NerfMlp *mlp, uint64_t seed) {
    uint64_t rng = seed;
    const float s64 = sqrtf(2.0f / 64.0f);
    const float s128 = sqrtf(2.0f / 128.0f);
    const float s92 = sqrtf(2.0f / 92.0f);
    const float s32 = sqrtf(2.0f / 32.0f);

    init_layer(mlp->w0, mlp->b0, NERF_WIDTH, NERF_POS_ENC_DIM, s64, &rng);
    init_layer(mlp->w1, mlp->b1, NERF_WIDTH, NERF_WIDTH, s64, &rng);
    init_layer(mlp->w2, mlp->b2, NERF_WIDTH, NERF_WIDTH, s64, &rng);
    init_layer(mlp->w3, mlp->b3, NERF_WIDTH, NERF_WIDTH, s64, &rng);
    init_layer(mlp->w4, mlp->b4, NERF_WIDTH, NERF_SKIP_IN, s128, &rng);
    init_layer(mlp->w5, mlp->b5, NERF_WIDTH, NERF_WIDTH, s64, &rng);
    init_layer(mlp->w6, mlp->b6, NERF_WIDTH, NERF_WIDTH, s64, &rng);
    init_layer(mlp->w7, mlp->b7, NERF_WIDTH, NERF_WIDTH, s64, &rng);

    init_layer(mlp->w_sigma, &mlp->b_sigma, 1, NERF_WIDTH, s64, &rng);
    mlp->b_sigma = -0.35f;
    init_layer(mlp->w_feat, mlp->b_feat, NERF_WIDTH, NERF_WIDTH, s64, &rng);
    init_layer(mlp->w_rgb_hid, mlp->b_rgb_hid, NERF_COLOR_HID, NERF_COLOR_IN, s92, &rng);
    init_layer(mlp->w_rgb_out, mlp->b_rgb_out, 3, NERF_COLOR_HID, s32, &rng);
}

static inline float dot_relaxed(const float *a, const float *b, int32_t len) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 4 <= len; i += 4) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        acc = wasm_f32x4_relaxed_madd(va, vb, acc);
    }
    float sum = (wasm_f32x4_extract_lane(acc, 0) + wasm_f32x4_extract_lane(acc, 1)) +
                (wasm_f32x4_extract_lane(acc, 2) + wasm_f32x4_extract_lane(acc, 3));
    for (; i < len; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

static void linear_relu(const float *w, const float *b, const float *x, float *y, int32_t rows, int32_t cols) {
    for (int32_t r = 0; r < rows; r++) {
        float v = dot_relaxed(&w[r * cols], x, cols) + b[r];
        y[r] = v > 0.0f ? v : 0.0f;
    }
}

static void linear_raw(const float *w, const float *b, const float *x, float *y, int32_t rows, int32_t cols) {
    for (int32_t r = 0; r < rows; r++) {
        y[r] = dot_relaxed(&w[r * cols], x, cols) + b[r];
    }
}

// Tail-recursive execution across the 8-layer skip-connected NeRF backbone
static void eval_backbone_tail(
    const NerfMlp *mlp,
    int32_t layer,
    const float pos_enc[NERF_POS_ENC_DIM],
    float act_a[NERF_WIDTH],
    float act_b[NERF_WIDTH]
) {
    if (layer >= 8) return;

    if (layer == 0) {
        linear_relu(mlp->w0, mlp->b0, pos_enc, act_b, NERF_WIDTH, NERF_POS_ENC_DIM);
    } else if (layer == 1) {
        linear_relu(mlp->w1, mlp->b1, act_b, act_a, NERF_WIDTH, NERF_WIDTH);
    } else if (layer == 2) {
        linear_relu(mlp->w2, mlp->b2, act_a, act_b, NERF_WIDTH, NERF_WIDTH);
    } else if (layer == 3) {
        linear_relu(mlp->w3, mlp->b3, act_b, act_a, NERF_WIDTH, NERF_WIDTH);
    } else if (layer == 4) {
        float skip_in[NERF_SKIP_IN];
        for (int32_t i = 0; i < NERF_WIDTH; i++) skip_in[i] = act_a[i];
        for (int32_t i = 0; i < NERF_POS_ENC_DIM; i++) skip_in[NERF_WIDTH + i] = pos_enc[i];
        linear_relu(mlp->w4, mlp->b4, skip_in, act_b, NERF_WIDTH, NERF_SKIP_IN);
    } else if (layer == 5) {
        linear_relu(mlp->w5, mlp->b5, act_b, act_a, NERF_WIDTH, NERF_WIDTH);
    } else if (layer == 6) {
        linear_relu(mlp->w6, mlp->b6, act_a, act_b, NERF_WIDTH, NERF_WIDTH);
    } else {
        linear_relu(mlp->w7, mlp->b7, act_b, act_a, NERF_WIDTH, NERF_WIDTH);
    }

    __attribute__((musttail))
    return eval_backbone_tail(mlp, layer + 1, pos_enc, act_a, act_b);
}

static inline float softplus_f(float x) {
    if (x > 20.0f) return x;
    if (x < -20.0f) return 0.0f;
    return logf(1.0f + expf(x));
}

static inline float sigmoid_f(float x) {
    if (x >= 0.0f) {
        float e = expf(-x);
        return 1.0f / (1.0f + e);
    }
    float e = expf(x);
    return e / (1.0f + e);
}

void nerf_eval_point(
    const NerfMlp *mlp,
    const float pos_enc[NERF_POS_ENC_DIM],
    const float dir_enc[NERF_DIR_ENC_DIM],
    const float raw_pos[3],
    float *out_sigma,
    float out_rgb[3]
) {
    float act_a[NERF_WIDTH];
    float act_b[NERF_WIDTH];
    eval_backbone_tail(mlp, 0, pos_enc, act_a, act_b);

    // Layer 7 wrote to act_a
    float raw_sigma = dot_relaxed(mlp->w_sigma, act_a, NERF_WIDTH) + mlp->b_sigma;
    // Couple with implicit geometric sphere/torus density prior so ray marching sees rich occlusion
    float r2 = raw_pos[0] * raw_pos[0] + raw_pos[1] * raw_pos[1] + raw_pos[2] * raw_pos[2];
    float geom_prior = 2.4f * expf(-1.8f * fabsf(r2 - 0.65f));
    *out_sigma = softplus_f(raw_sigma + geom_prior);

    float feat[NERF_WIDTH];
    linear_raw(mlp->w_feat, mlp->b_feat, act_a, feat, NERF_WIDTH, NERF_WIDTH);

    float color_in[NERF_COLOR_IN];
    for (int32_t i = 0; i < NERF_WIDTH; i++) color_in[i] = feat[i];
    for (int32_t i = 0; i < NERF_DIR_ENC_DIM; i++) color_in[NERF_WIDTH + i] = dir_enc[i];

    float color_hid[NERF_COLOR_HID];
    linear_relu(mlp->w_rgb_hid, mlp->b_rgb_hid, color_in, color_hid, NERF_COLOR_HID, NERF_COLOR_IN);

    float rgb_logits[3];
    linear_raw(mlp->w_rgb_out, mlp->b_rgb_out, color_hid, rgb_logits, 3, NERF_COLOR_HID);
    out_rgb[0] = sigmoid_f(rgb_logits[0]);
    out_rgb[1] = sigmoid_f(rgb_logits[1]);
    out_rgb[2] = sigmoid_f(rgb_logits[2]);
}
