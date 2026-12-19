#include "bandit.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <wasm_simd128.h>

static void build_true_weights(float w[NUM_ARMS][FEAT_DIM], int phase) {
    for (int a = 0; a < NUM_ARMS; a++) {
        for (int f = 0; f < FEAT_DIM; f++) {
            float angle = 0.37f * (float)(a + 1) + 0.53f * (float)(f + 1) + 1.15f * (float)phase;
            w[a][f] = 0.42f * sinf(angle) + 0.18f * cosf(2.0f * angle);
        }
    }
}

static void generate_context(uint64_t *rng, float x[FEAT_DIM]) {
    float norm2 = 0.0f;
    for (int f = 0; f < FEAT_DIM; f++) {
        uint64_t v = glorp_splitmix64(rng);
        float s = ((float)((int32_t)(v >> 33) - 0x40000000)) * (1.0f / (float)0x40000000);
        x[f] = s;
        norm2 += s * s;
    }
    float inv_norm = 1.0f / sqrtf(norm2 + 1e-6f);
    v128_t vinv = wasm_f32x4_splat(inv_norm);
    for (int f = 0; f < FEAT_DIM; f += 4) {
        v128_t vx = wasm_v128_load(&x[f]);
        wasm_v128_store(&x[f], wasm_f32x4_mul(vx, vinv));
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    LinUcbAgent *linucb = (LinUcbAgent *)glorp_calloc(1, sizeof(LinUcbAgent));
    ThompsonAgent *thompson = (ThompsonAgent *)glorp_calloc(1, sizeof(ThompsonAgent));
    Ucb1TunedAgent *ucb1 = (Ucb1TunedAgent *)glorp_calloc(1, sizeof(Ucb1TunedAgent));

    linucb_init(linucb, 0.85f, 0.5f);
    thompson_init(thompson, 0.996f);
    ucb1_init(ucb1);

    uint64_t rng = 0x5f3759df1234abcdULL;
    _Alignas(16) float x[FEAT_DIM];
    float true_w[NUM_ARMS][FEAT_DIM];
    float lin_regret = 0.0f;
    float ts_regret = 0.0f;

    // 1. Contextual boss attack-pattern adaptation across 4 phase shifts (2000 rounds)
    for (int round = 0; round < 2000; round++) {
        if ((round % 500) == 0) {
            build_true_weights(true_w, round / 500);
        }
        generate_context(&rng, x);

        float best_expected = -1e9f;
        float expected[NUM_ARMS];
        for (int a = 0; a < NUM_ARMS; a++) {
            float s = 0.0f;
            for (int f = 0; f < FEAT_DIM; f++) {
                s += true_w[a][f] * x[f];
            }
            float prob = 1.0f / (1.0f + expf(-3.2f * s));
            expected[a] = prob;
            if (prob > best_expected) best_expected = prob;
        }

        int arm = linucb_select(linucb, x);
        float noise_u = ((float)((uint32_t)(glorp_splitmix64(&rng) >> 40))) * (1.0f / 16777216.0f);
        float reward = expected[arm] + 0.08f * (noise_u - 0.5f);
        linucb_update(linucb, arm, x, reward);
        lin_regret += (best_expected - expected[arm]);
    }

    // 2. Non-stationary Beta-Bernoulli Thompson Sampling vs UCB1-Tuned (2000 rounds)
    for (int round = 0; round < 2000; round++) {
        int phase = round / 500;
        float best_p = 0.0f;
        float probs[NUM_ARMS];
        for (int a = 0; a < NUM_ARMS; a++) {
            int shifted = (a + phase * 3) % NUM_ARMS;
            probs[a] = 0.14f + 0.72f * expf(-0.22f * (float)shifted);
            if (probs[a] > best_p) best_p = probs[a];
        }

        int ts_arm = thompson_select(thompson, &rng);
        float u_ts = ((float)((uint32_t)(glorp_splitmix64(&rng) >> 40))) * (1.0f / 16777216.0f);
        float r_ts = (u_ts < probs[ts_arm]) ? 1.0f : 0.0f;
        thompson_update(thompson, ts_arm, r_ts);
        ts_regret += (best_p - probs[ts_arm]);

        int ucb_arm = ucb1_select(ucb1);
        float u_ucb = ((float)((uint32_t)(glorp_splitmix64(&rng) >> 40))) * (1.0f / 16777216.0f);
        float r_ucb = (u_ucb < probs[ucb_arm]) ? 1.0f : 0.0f;
        ucb1_update(ucb1, ucb_arm, r_ucb);
    }

    // Pack quantized learned matrices, posterior states, and regret metrics for XXH3 digest
    int32_t *digest = (int32_t *)glorp_malloc(sizeof(int32_t) * 256);
    int k = 0;
    for (int a = 0; a < NUM_ARMS; a++) {
        float trace = 0.0f;
        for (int d = 0; d < FEAT_DIM; d++) {
            trace += linucb->a_inv[a][d][d];
        }
        digest[k++] = (int32_t)(linucb->theta[a][0] * 10000.0f);
        digest[k++] = (int32_t)(linucb->theta[a][7] * 10000.0f);
        digest[k++] = (int32_t)(trace * 1000.0f);
        digest[k++] = (int32_t)linucb->pulls[a];
        digest[k++] = (int32_t)(thompson->alpha_post[a] * 100.0f);
        digest[k++] = (int32_t)(thompson->beta_post[a] * 100.0f);
        digest[k++] = (int32_t)thompson->pulls[a];
        digest[k++] = (int32_t)ucb1->pulls[a];
    }
    digest[k++] = (int32_t)(linucb->total_reward * 100.0f);
    digest[k++] = (int32_t)(lin_regret * 100.0f);
    digest[k++] = (int32_t)(thompson->total_reward * 100.0f);
    digest[k++] = (int32_t)(ts_regret * 100.0f);
    digest[k++] = (int32_t)(ucb1->total_reward * 100.0f);

    return XXH64(digest, (size_t)k * sizeof(int32_t), 0x20261218ULL);
}
