#include "sampler.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static void synthesize_step_logits(float *logits, uint32_t step, uint32_t prev_token, uint64_t *rng) {
    /* Generate heavy-tailed Zipf-like LLM logit spectrum with localized high-score peaks */
    uint32_t peak_base = (prev_token * 131u + step * 997u) % VOCAB_SIZE;
    for (uint32_t i = 0; i < VOCAB_SIZE; i++) {
        float u = (float)((uint32_t)(glorp_splitmix64(rng) >> 40)) / 16777216.0f;
        float base = -4.5f + 2.8f * u - 0.00004f * (float)i;
        logits[i] = base;
    }

    /* Inject ~48 plausible candidate peaks */
    for (uint32_t k = 0; k < 48u; k++) {
        uint32_t tid = (peak_base + k * 631u + (uint32_t)(glorp_splitmix64(rng) & 127u)) % VOCAB_SIZE;
        float boost = 7.2f - 0.11f * (float)k;
        logits[tid] += boost;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    float *logits = (float *)glorp_malloc(VOCAB_SIZE * sizeof(float));
    float *probs = (float *)glorp_malloc(VOCAB_SIZE * sizeof(float));
    SamplerCandidate *cands = (SamplerCandidate *)glorp_malloc(256u * sizeof(SamplerCandidate));
    uint16_t *token_counts = (uint16_t *)glorp_calloc(VOCAB_SIZE, sizeof(uint16_t));

    static const SamplerConfig configs[4] = {
        { 0.70f, 40u, 0.90f, 0.05f, 1.12f, 0.08f, 0.05f },
        { 0.95f, 80u, 0.95f, 0.02f, 1.08f, 0.04f, 0.02f },
        { 0.45f, 24u, 0.85f, 0.08f, 1.18f, 0.10f, 0.06f },
        { 1.10f, 64u, 0.92f, 0.04f, 1.05f, 0.05f, 0.03f },
    };

    uint64_t rng_logits = 0x544F50504E55434CULL;
    uint64_t rng_sample = 0xCAFEBABE13572468ULL;
    uint32_t prev_token = 1024u;

    uint32_t trace[24 * 4];
    int32_t prob_q[24];

    for (uint32_t step = 0; step < 24u; step++) {
        synthesize_step_logits(logits, step, prev_token, &rng_logits);
        const SamplerConfig *cfg = &configs[step & 3u];
        SampleOutcome out = sample_logits_step(logits, probs, cands, token_counts, cfg, &rng_sample);

        token_counts[out.sampled_token]++;
        prev_token = out.sampled_token;

        trace[step * 4u + 0u] = out.sampled_token;
        trace[step * 4u + 1u] = out.minp_survivors;
        trace[step * 4u + 2u] = out.nucleus_count;
        trace[step * 4u + 3u] = (uint32_t)(out.nucleus_mass * 10000.0f);

        /* Pack top_prob using SIMD128 trunc_sat */
        v128_t vp = wasm_f32x4_splat(out.top_prob * 100000.0f);
        v128_t vq = wasm_i32x4_trunc_sat_f32x4(vp);
        prob_q[step] = wasm_i32x4_extract_lane(vq, 0);
    }

    uint64_t h1 = XXH3_64bits(trace, sizeof(trace));
    uint64_t h2 = XXH3_64bits(prob_q, sizeof(prob_q));
    return h1 ^ (h2 * 1099511628211ULL);
}
