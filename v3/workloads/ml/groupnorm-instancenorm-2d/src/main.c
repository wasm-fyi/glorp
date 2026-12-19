#include "norm2d.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>

static void fill_nchw_unet_map(TensorNCHW *t, uint64_t seed) {
    uint64_t rng = seed;
    int32_t hw = t->h * t->w;
    for (int32_t b = 0; b < t->n; b++) {
        for (int32_t c = 0; c < t->c; c++) {
            float ch_bias = (float)((c % 7) - 3) * 0.45f;
            float ch_amp = 0.6f + 0.12f * (float)(c & 3);
            float *dst = &t->data[((size_t)b * (size_t)t->c + (size_t)c) * (size_t)hw];
            for (int32_t y = 0; y < t->h; y++) {
                for (int32_t x = 0; x < t->w; x++) {
                    float u = (float)((glorp_splitmix64(&rng) >> 40) & 0xFFFFu) / 65535.0f - 0.5f;
                    float spatial = sinf(0.19f * (float)(x + 1) + 0.13f * (float)(c + 1)) *
                                    cosf(0.17f * (float)(y + 1) - 0.09f * (float)(b + 1));
                    dst[y * t->w + x] = ch_bias + ch_amp * spatial + 0.35f * u;
                }
            }
        }
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t digest = glorp_fnv1a64_init();

    // Stage 1: Diffusion UNet GroupNorm (N=2, C=32, H=32, W=32, G=8) + SiLU
    const int32_t n1 = 2, c1 = 32, h1 = 32, w1 = 32, g1 = 8;
    const size_t sz1 = (size_t)n1 * (size_t)c1 * (size_t)h1 * (size_t)w1;
    TensorNCHW in1 = { n1, c1, h1, w1, (float *)glorp_malloc(sz1 * sizeof(float)) };
    TensorNCHW mid1 = { n1, c1, h1, w1, (float *)glorp_malloc(sz1 * sizeof(float)) };
    TensorNCHW out1 = { n1, c1, h1, w1, (float *)glorp_malloc(sz1 * sizeof(float)) };

    float *gamma1 = (float *)glorp_malloc((size_t)c1 * sizeof(float));
    float *beta1 = (float *)glorp_malloc((size_t)c1 * sizeof(float));
    float *stats1 = (float *)glorp_malloc((size_t)(n1 * c1 * 2) * sizeof(float));
    for (int32_t c = 0; c < c1; c++) {
        gamma1[c] = 0.85f + 0.02f * (float)c;
        beta1[c] = -0.15f + 0.015f * (float)(c % 11);
    }

    fill_nchw_unet_map(&in1, 0xD1FF0510E111ULL);
    norm2d_groupnorm_silu(&in1, &mid1, gamma1, beta1, g1, 1e-5f, true, stats1);

    // Stage 2: Style-Transfer InstanceNorm (N=2, C=32, H=32, W=32, G=C=32) on mid1 -> out1
    norm2d_groupnorm_silu(&mid1, &out1, gamma1, beta1, c1, 1e-5f, false, stats1);

    int64_t *qbuf = (int64_t *)glorp_malloc(sz1 * sizeof(int64_t));
    for (size_t i = 0; i < sz1; i++) {
        qbuf[i] = (int64_t)(out1.data[i] * 10000.0f);
    }
    digest = glorp_fnv1a64_u64(digest, XXH64(qbuf, sz1 * sizeof(int64_t), 0x4242ULL));

    for (int32_t i = 0; i < n1 * c1 * 2; i++) {
        digest = glorp_fnv1a64_u64(digest, (uint64_t)(int64_t)(stats1[i] * 100000.0f));
    }

    return digest;
}
