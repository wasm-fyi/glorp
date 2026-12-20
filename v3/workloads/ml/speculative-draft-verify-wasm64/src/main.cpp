#include "glorp_shim.h"
#include "speculative.hpp"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static inline float next_uniform(uint64_t *rng) {
    uint64_t r = glorp_splitmix64(rng);
    return static_cast<float>(r & 0xFFFFFFULL) / 16777216.0f;
}

static void synthesize_logits(uint64_t *rng, uint32_t vocab_size, uint32_t peak_center,
                              float sharpness, float *out) {
    for (uint32_t i = 0; i < vocab_size; i++) {
        int32_t dist = static_cast<int32_t>(i) - static_cast<int32_t>(peak_center);
        if (dist < 0) dist = -dist;
        float base = -sharpness * static_cast<float>(dist % 37);
        float jitter = (next_uniform(rng) - 0.5f) * 1.1f;
        out[i] = base + jitter;
    }
}

extern "C" __attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    const uint32_t V = 512u;
    const uint32_t GAMMA = 8u;
    const uint32_t ROUNDS = 64u;

    float *logits_t = static_cast<float *>(glorp_malloc(V * sizeof(float)));
    float *logits_d = static_cast<float *>(glorp_malloc(V * sizeof(float)));
    float *p_seq = static_cast<float *>(glorp_malloc((GAMMA + 1u) * V * sizeof(float)));
    float *q_seq = static_cast<float *>(glorp_malloc(GAMMA * V * sizeof(float)));
    float *residual = static_cast<float *>(glorp_malloc(V * sizeof(float)));
    uint32_t *draft_toks = static_cast<uint32_t *>(glorp_malloc(GAMMA * sizeof(uint32_t)));
    uint32_t *emitted = static_cast<uint32_t *>(glorp_malloc((GAMMA + 1u) * sizeof(uint32_t)));
    float *uniforms = static_cast<float *>(glorp_malloc(GAMMA * sizeof(float)));

    if (!logits_t || !logits_d || !p_seq || !q_seq || !residual ||
        !draft_toks || !emitted || !uniforms) {
        return 0xDEAD0001ULL;
    }

    spec::SamplingConfig cfg_target = { 0.85f, 64u, 0.92f };
    spec::SamplingConfig cfg_draft = { 0.90f, 64u, 0.95f };
    spec::VerifyStats stats = { 0u, 0u, 0u, 0.0f };

    uint64_t rng = 0xD1B54A32D192ED03ULL;
    uint64_t h = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < ROUNDS; round++) {
        uint32_t center = static_cast<uint32_t>(glorp_splitmix64(&rng) % V);
        for (uint32_t t = 0; t <= GAMMA; t++) {
            uint32_t step_center = (center + t * 29u) % V;
            synthesize_logits(&rng, V, step_center, 0.35f, logits_t);
            spec::logits_to_probs(logits_t, V, cfg_target, p_seq + t * V);

            if (t < GAMMA) {
                /* Draft shares structure with target plus mild model mismatch */
                float mismatch = ((round & 3u) == 0u) ? 0.85f : 0.25f;
                for (uint32_t i = 0; i < V; i++) {
                    logits_d[i] = logits_t[i] + (next_uniform(&rng) - 0.5f) * mismatch;
                }
                spec::logits_to_probs(logits_d, V, cfg_draft, q_seq + t * V);
                draft_toks[t] = spec::sample_categorical(q_seq + t * V, V, next_uniform(&rng));
                uniforms[t] = next_uniform(&rng);
            }
        }

        if (round == 0) {
            if (!spec::verify_lossless_marginal_identity(p_seq, q_seq, V, residual)) {
                return 0xDEAD0002ULL;
            }
        }

        float bonus_u = next_uniform(&rng);
        uint32_t n_emit = spec::verify_speculative_step(
            p_seq, q_seq, draft_toks, GAMMA, V, uniforms, bonus_u, emitted, residual, stats);

        if (n_emit == 0 || n_emit > GAMMA + 1u) {
            return 0xDEAD0003ULL;
        }

        h = XXH64(emitted, n_emit * sizeof(uint32_t), h ^ round);
        int32_t res_q[64];
        for (uint32_t i = 0; i < 64u; i++) {
            res_q[i] = static_cast<int32_t>(residual[i] * 1048576.0f);
        }
        h = XXH64(res_q, sizeof(res_q), h);
    }

    h = glorp_fnv1a64_u64(h, stats.accepted_draft_tokens);
    h = glorp_fnv1a64_u64(h, stats.total_emitted_tokens);
    h = glorp_fnv1a64_u64(h, stats.rejections);

    glorp_free(uniforms);
    glorp_free(emitted);
    glorp_free(draft_toks);
    glorp_free(residual);
    glorp_free(q_seq);
    glorp_free(p_seq);
    glorp_free(logits_d);
    glorp_free(logits_t);
    return h;
}
