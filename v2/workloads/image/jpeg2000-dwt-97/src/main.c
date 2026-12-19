#include "dwt.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    int32_t *orig_i32 = (int32_t *)glorp_malloc(DWT_N * sizeof(int32_t));
    int32_t *work_i32 = (int32_t *)glorp_malloc(DWT_N * sizeof(int32_t));
    float   *orig_f32 = (float *)glorp_malloc(DWT_N * sizeof(float));
    float   *work_f32 = (float *)glorp_malloc(DWT_N * sizeof(float));
    int32_t *q_97     = (int32_t *)glorp_malloc(DWT_N * sizeof(int32_t));

    // Synthesize natural + geometric 12-bit image data
    for (int y = 0; y < DWT_H; y++) {
        float fy = (float)y;
        for (int x = 0; x < DWT_W; x++) {
            float fx = (float)x;
            float n = stb_perlin_fbm_noise3(fx * 0.04f, fy * 0.04f, 0.71f, 2.0f, 0.5f, 4);
            float step = ((x > 30 && x < 96 && y > 28 && y < 100) ? 450.0f : 0.0f);
            float ring = 260.0f * sinf(0.18f * sqrtf((fx - 64.0f) * (fx - 64.0f) + (fy - 64.0f) * (fy - 64.0f)));
            float val = 1024.0f + 580.0f * n + step + ring;
            int idx = y * DWT_W + x;
            orig_f32[idx] = val;
            work_f32[idx] = val;
            int32_t iv = (int32_t)floorf(val + 0.5f);
            orig_i32[idx] = iv;
            work_i32[idx] = iv;
        }
    }

    // 1. Reversible 5/3 integer lifting DWT (4 levels) + hash subbands + exact lossless inverse check
    dwt53_forward_2d(work_i32, DWT_W, DWT_W, DWT_H, DWT_LEVELS);
    uint64_t h53 = XXH64(work_i32, DWT_N * sizeof(int32_t), 0x3533445754ULL);
    dwt53_inverse_2d(work_i32, DWT_W, DWT_W, DWT_H, DWT_LEVELS);

    for (int i = 0; i < DWT_N; i++) {
        if (work_i32[i] != orig_i32[i]) {
            return 0xDEAD530000000000ULL | (uint64_t)(uint32_t)i;
        }
    }

    // 2. Irreversible CDF 9/7 float lifting DWT (4 levels) + deadzone quant + inverse reconstruction
    dwt97_forward_2d(work_f32, DWT_W, DWT_W, DWT_H, DWT_LEVELS);
    dwt97_quantize_subbands(work_f32, DWT_W, DWT_W, DWT_H, DWT_LEVELS, q_97);
    uint64_t h97_q = XXH64(q_97, DWT_N * sizeof(int32_t), 0x3937515541ULL);
    dwt97_inverse_2d(work_f32, DWT_W, DWT_W, DWT_H, DWT_LEVELS);

    // Quantize reconstructed f32 image via SIMD saturating f2i
    const v128_t scale = wasm_f32x4_splat(16.0f);
    for (int i = 0; i < DWT_N; i += 4) {
        v128_t rec = wasm_v128_load(work_f32 + i);
        v128_t qrec = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(rec, scale));
        wasm_v128_store(work_i32 + i, qrec);
    }
    uint64_t h97_rec = XXH64(work_i32, DWT_N * sizeof(int32_t), 0x3937524543ULL);

    uint64_t acc = glorp_fnv1a64_init();
    acc = glorp_fnv1a64_u64(acc, h53);
    acc = glorp_fnv1a64_u64(acc, h97_q);
    acc = glorp_fnv1a64_u64(acc, h97_rec);
    return acc;
}
