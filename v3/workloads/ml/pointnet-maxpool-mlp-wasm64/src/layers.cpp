#include "pointnet.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float rand_unit(uint64_t *rng) {
    float u = (float)(glorp_splitmix64(rng) >> 40) * (1.0f / 16777216.0f);
    return u * 2.0f - 1.0f;
}

static inline float hsum_f32x4(v128_t v) {
    return wasm_f32x4_extract_lane(v, 0) +
           wasm_f32x4_extract_lane(v, 1) +
           wasm_f32x4_extract_lane(v, 2) +
           wasm_f32x4_extract_lane(v, 3);
}

static inline float dot_simd(const float *a, const float *b, int len) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    int i = 0;
    for (; i + 4 <= len; i += 4) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(va, vb));
    }
    float sum = hsum_f32x4(acc);
    for (; i < len; i++) {
        sum += a[i] * b[i];
    }
    return sum;
}

DenseLayer make_dense_layer(int in_dim, int out_dim, uint64_t *rng, float gain) {
    DenseLayer l;
    l.in_dim = in_dim;
    l.out_dim = out_dim;
    l.weights = (float *)glorp_malloc((size_t)(out_dim * in_dim) * sizeof(float));
    l.scale   = (float *)glorp_malloc((size_t)out_dim * sizeof(float));
    l.bias    = (float *)glorp_malloc((size_t)out_dim * sizeof(float));

    float s = gain / sqrtf((float)in_dim);
    for (int i = 0; i < out_dim * in_dim; i++) {
        l.weights[i] = rand_unit(rng) * s;
    }
    for (int o = 0; o < out_dim; o++) {
        l.scale[o] = 0.95f + 0.1f * rand_unit(rng);
        l.bias[o]  = 0.03f * rand_unit(rng);
    }
    return l;
}

void pointwise_mlp_relu(const DenseLayer &layer, const float *in_pts, int num_pts, float *out_pts) {
    const int in_d = layer.in_dim;
    const int out_d = layer.out_dim;
    const v128_t vzero = wasm_f32x4_splat(0.0f);

    for (int p = 0; p < num_pts; p++) {
        const float *x = in_pts + p * in_d;
        float *y = out_pts + p * out_d;
        for (int o = 0; o < out_d; o++) {
            const float *w = layer.weights + o * in_d;
            y[o] = dot_simd(w, x, in_d);
        }
        int o = 0;
        for (; o + 4 <= out_d; o += 4) {
            v128_t vy = wasm_v128_load(y + o);
            v128_t vs = wasm_v128_load(layer.scale + o);
            v128_t vb = wasm_v128_load(layer.bias + o);
            v128_t affine = wasm_f32x4_add(wasm_f32x4_mul(vy, vs), vb);
            wasm_v128_store(y + o, wasm_f32x4_max(affine, vzero));
        }
        for (; o < out_d; o++) {
            float v = y[o] * layer.scale[o] + layer.bias[o];
            y[o] = v > 0.0f ? v : 0.0f;
        }
    }
}

void global_maxpool_simd(const float *feats, int num_pts, int dim, float *out_vec) {
    for (int c = 0; c < dim; c += 4) {
        wasm_v128_store(out_vec + c, wasm_v128_load(feats + c));
    }
    for (int p = 1; p < num_pts; p++) {
        const float *row = feats + p * dim;
        for (int c = 0; c < dim; c += 4) {
            v128_t cur = wasm_v128_load(out_vec + c);
            v128_t val = wasm_v128_load(row + c);
            wasm_v128_store(out_vec + c, wasm_f32x4_max(cur, val));
        }
    }
}

void fc_forward(const DenseLayer &layer, const float *in_vec, float *out_vec, bool apply_relu) {
    const int in_d = layer.in_dim;
    const int out_d = layer.out_dim;
    for (int o = 0; o < out_d; o++) {
        float v = dot_simd(layer.weights + o * in_d, in_vec, in_d);
        v = v * layer.scale[o] + layer.bias[o];
        if (apply_relu && v < 0.0f) {
            v = 0.0f;
        }
        out_vec[o] = v;
    }
}
