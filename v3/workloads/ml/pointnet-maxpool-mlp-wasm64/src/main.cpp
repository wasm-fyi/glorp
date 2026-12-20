#include "pointnet.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

static uint64_t hash_quantized(uint64_t h, const float *vals, int count, float scale) {
    int32_t *q = (int32_t *)glorp_malloc((size_t)(count + 4) * sizeof(int32_t));
    v128_t vs = wasm_f32x4_splat(scale);
    v128_t vlo = wasm_f32x4_splat(-1000000000.0f);
    v128_t vhi = wasm_f32x4_splat(1000000000.0f);
    int i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t v = wasm_f32x4_mul(wasm_v128_load(vals + i), vs);
        v = wasm_f32x4_min(wasm_f32x4_max(v, vlo), vhi);
        wasm_v128_store(q + i, wasm_i32x4_trunc_sat_f32x4(v));
    }
    for (; i < count; i++) {
        float v = vals[i] * scale;
        if (v < -1e9f) v = -1e9f;
        if (v > 1e9f) v = 1e9f;
        q[i] = (int32_t)v;
    }
    return glorp_fnv1a64_u64(h, XXH64(q, (size_t)count * sizeof(int32_t), 0x9E3779B97F4A7C15ULL));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    PointNetModel model = build_pointnet_model(0x506F696E744E6574ULL);
    PointNetWorkspace ws = alloc_workspace();

    float *pts = (float *)glorp_malloc((size_t)(NUM_POINTS * 3) * sizeof(float));
    float *shuffled_pts = (float *)glorp_malloc((size_t)(NUM_POINTS * 3) * sizeof(float));
    float tnet_mat[9];
    float global_feat[256];
    float probs[NUM_CLASSES];

    float ref_feat[256];
    float ref_probs[NUM_CLASSES];
    float shuf_tnet[9];
    float shuf_feat[256];
    float shuf_probs[NUM_CLASSES];

    uint64_t h = glorp_fnv1a64_init();

    for (int c = 0; c < NUM_CLOUDS; c++) {
        generate_point_cloud(c, 0x3D4C5E6F00010000ULL + (uint64_t)c * 97ULL, pts);
        pointnet_classify(model, pts, ws, tnet_mat, global_feat, probs);

        h = hash_quantized(h, tnet_mat, 9, 100000.0f);
        h = hash_quantized(h, global_feat, 256, 100000.0f);
        h = hash_quantized(h, probs, NUM_CLASSES, 1000000.0f);

        if (c == 0) {
            for (int i = 0; i < 256; i++) ref_feat[i] = global_feat[i];
            for (int i = 0; i < NUM_CLASSES; i++) ref_probs[i] = probs[i];
            for (int i = 0; i < NUM_POINTS * 3; i++) shuffled_pts[i] = pts[i];

            /* Fisher-Yates permute point cloud #0 to verify permutation invariance */
            uint64_t prng = 0x1122334455667788ULL;
            for (int i = NUM_POINTS - 1; i > 0; i--) {
                int j = (int)(glorp_splitmix64(&prng) % (uint64_t)(i + 1));
                for (int k = 0; k < 3; k++) {
                    float tmp = shuffled_pts[i * 3 + k];
                    shuffled_pts[i * 3 + k] = shuffled_pts[j * 3 + k];
                    shuffled_pts[j * 3 + k] = tmp;
                }
            }
            pointnet_classify(model, shuffled_pts, ws, shuf_tnet, shuf_feat, shuf_probs);

            float max_err = 0.0f;
            for (int i = 0; i < 256; i++) {
                float e = fabsf(ref_feat[i] - shuf_feat[i]);
                if (e > max_err) max_err = e;
            }
            for (int i = 0; i < NUM_CLASSES; i++) {
                float e = fabsf(ref_probs[i] - shuf_probs[i]);
                if (e > max_err) max_err = e;
            }
            if (max_err > 1e-4f) {
                return 0xDEAD0001ULL;
            }
        }
    }

    return h;
}
