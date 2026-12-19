#include "glorp_shim.h"
#include "lora.h"
#include "nf4.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>
#include <string.h>

static float synth_normal_approx(uint64_t *rng, float scale) {
    /* Central Limit Theorem sum of 4 uniforms -> bell-shaped [-2, 2] * scale */
    float sum = 0.0f;
    for (int i = 0; i < 4; i++) {
        uint64_t r = glorp_splitmix64(rng);
        float u = (float)(r & 0xFFFFFFu) / 16777216.0f;
        sum += (u - 0.5f);
    }
    return sum * scale;
}

static int verify_nf4_codebook(void) {
    if (NF4_LUT[7] != 0.0f) return 0;
    if (NF4_LUT[0] != -1.0f || NF4_LUT[15] != 1.0f) return 0;
    for (int i = 1; i < 16; i++) {
        if (!(NF4_LUT[i - 1] < NF4_LUT[i])) return 0;
    }
    return 1;
}

static uint64_t hash_quantized_f32(const float *buf, uint32_t count, uint64_t seed) {
    int32_t *q = (int32_t *)glorp_malloc(count * sizeof(int32_t));
    if (!q) return 0;
    for (uint32_t i = 0; i < count; i++) {
        float v = buf[i];
        if (v > 64.0f) v = 64.0f;
        if (v < -64.0f) v = -64.0f;
        q[i] = (int32_t)(v * 65536.0f + (v >= 0.0f ? 0.5f : -0.5f));
    }
    uint64_t h = XXH64(q, (size_t)count * sizeof(int32_t), seed);
    glorp_free(q);
    return h;
}

static uint64_t run_layer(uint64_t *rng, uint32_t m, uint32_t k, uint32_t n, float alpha,
                          uint64_t layer_seed) {
    float *x = (float *)glorp_malloc((size_t)m * k * sizeof(float));
    float *w_base = (float *)glorp_malloc((size_t)k * n * sizeof(float));
    float *w_deq = (float *)glorp_malloc((size_t)k * n * sizeof(float));
    float *w_merged = (float *)glorp_malloc((size_t)k * n * sizeof(float));
    float *y_fused = (float *)glorp_malloc((size_t)m * n * sizeof(float));
    float *y_merged = (float *)glorp_malloc((size_t)m * n * sizeof(float));

    LoraAdapter lora;
    lora.k_dim = k;
    lora.n_dim = n;
    lora.alpha = alpha;
    lora.a = (float *)glorp_malloc((size_t)k * LORA_RANK * sizeof(float));
    lora.b = (float *)glorp_malloc((size_t)LORA_RANK * n * sizeof(float));

    if (!x || !w_base || !w_deq || !w_merged || !y_fused || !y_merged || !lora.a || !lora.b) {
        return 0xDEAD0002ULL;
    }

    for (uint32_t i = 0; i < m * k; i++) x[i] = synth_normal_approx(rng, 0.35f);
    for (uint32_t i = 0; i < k * n; i++) {
        uint32_t blk = i / NF4_BLOCK_SIZE;
        float blk_gain = 0.08f + 0.03f * (float)(blk % 7u);
        w_base[i] = synth_normal_approx(rng, blk_gain);
    }
    for (uint32_t i = 0; i < k * LORA_RANK; i++) lora.a[i] = synth_normal_approx(rng, 0.12f);
    for (uint32_t i = 0; i < LORA_RANK * n; i++) lora.b[i] = synth_normal_approx(rng, 0.08f);

    Nf4Matrix qmat;
    if (nf4_quantize_matrix(w_base, k, n, &qmat) != 0) {
        return 0xDEAD0003ULL;
    }

    /* Verify NF4 dequantization reconstruction error is bounded */
    nf4_dequantize_matrix(&qmat, w_deq);
    float sq_err = 0.0f, sq_ref = 0.0f;
    for (uint32_t i = 0; i < k * n; i++) {
        float d = w_deq[i] - w_base[i];
        sq_err += d * d;
        sq_ref += w_base[i] * w_base[i];
    }
    if (sq_err > 0.05f * sq_ref) {
        return 0xDEAD0004ULL;
    }

    /* Execute fused QLoRA forward pass and merged-weight reference pass */
    qlora_forward(x, m, &qmat, &lora, y_fused);
    qlora_merge_weights(&qmat, &lora, w_merged);
    dense_gemm(x, m, k, n, w_merged, y_merged);

    /* Verify fused QLoRA matches merged dense GEMM within float rounding */
    float max_diff = 0.0f;
    for (uint32_t i = 0; i < m * n; i++) {
        float diff = fabsf(y_fused[i] - y_merged[i]);
        if (diff > max_diff) max_diff = diff;
    }
    if (max_diff > 1e-3f) {
        return 0xDEAD0005ULL;
    }

    uint64_t h1 = hash_quantized_f32(y_fused, m * n, layer_seed);
    uint64_t h2 = hash_quantized_f32(w_merged, k * n, h1 ^ 0x9E3779B97F4A7C15ULL);
    uint64_t h3 = XXH64(qmat.packed_weights, (size_t)(k * n) / 2u, h2);

    nf4_free_matrix(&qmat);
    glorp_free(lora.b);
    glorp_free(lora.a);
    glorp_free(y_merged);
    glorp_free(y_fused);
    glorp_free(w_merged);
    glorp_free(w_deq);
    glorp_free(w_base);
    glorp_free(x);
    return h3;
}

__attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_nf4_codebook()) {
        return 0xDEAD0001ULL;
    }

    uint64_t rng = 0x517CC1B727220A95ULL;
    uint64_t h = glorp_fnv1a64_init();

    /* Three transformer MLP/attention projections */
    uint64_t l1 = run_layer(&rng, 16u, 256u, 256u, 32.0f, 0x1111222233334444ULL);
    if ((l1 >> 16) == 0xDEADULL) return l1;
    h = glorp_fnv1a64_u64(h, l1);

    uint64_t l2 = run_layer(&rng, 16u, 256u, 384u, 16.0f, 0x5555666677778888ULL);
    if ((l2 >> 16) == 0xDEADULL) return l2;
    h = glorp_fnv1a64_u64(h, l2);

    uint64_t l3 = run_layer(&rng, 16u, 384u, 256u, 32.0f, 0x9999AAAABBBBCCCCULL);
    if ((l3 >> 16) == 0xDEADULL) return l3;
    h = glorp_fnv1a64_u64(h, l3);

    return h;
}
