#include "beam.h"
#include "glorp_shim.h"
#define XXH_STATIC_LINKING_ONLY
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

static uint64_t verify_kat(BeamWorkspace *ws) {
    /* 1. Wu length penalty exact values */
    float lp1 = wu_length_penalty(1u, 0.6f);
    if (fabsf(lp1 - 1.0f) > 1e-6f) return 0xDEAD0001ULL;

    float lp19 = wu_length_penalty(19u, 0.6f);
    float expected_lp19 = powf(4.0f, 0.6f);
    if (fabsf(lp19 - expected_lp19) > 1e-5f) return 0xDEAD0002ULL;

    /* 2. Decode with 3-gram blocking and verify zero repeated 3-grams */
    Hypothesis hyps[MAX_BEAM];
    BeamConfig cfg = {
        .beam_width = 6u,
        .max_steps = 32u,
        .ngram_block_size = 3u,
        .wu_alpha = 0.6f,
        .seed = 0xBEEF0001ULL
    };
    uint32_t n = beam_search_decode(ws, &cfg, hyps, MAX_BEAM);
    if (n == 0u) return 0xDEAD0003ULL;

    for (uint32_t i = 0; i < n; i++) {
        if (!check_no_repeat_ngrams(hyps[i].tokens, hyps[i].length, 3u)) {
            return 0xDEAD0004ULL;
        }
        if (i > 0u && hyps[i].wu_score > hyps[i - 1u].wu_score + 1e-6f) {
            return 0xDEAD0005ULL;
        }
    }
    return 0ULL;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    BeamWorkspace *ws = beam_ws_create(0x4245414D53454152ULL);
    uint64_t err = verify_kat(ws);
    if (err != 0ULL) return err;

    const BeamConfig configs[4] = {
        { .beam_width = 8u, .max_steps = 44u, .ngram_block_size = 3u, .wu_alpha = 0.60f, .seed = 0x1122334455667788ULL },
        { .beam_width = 8u, .max_steps = 48u, .ngram_block_size = 4u, .wu_alpha = 0.75f, .seed = 0x9E3779B97F4A7C15ULL },
        { .beam_width = 6u, .max_steps = 40u, .ngram_block_size = 3u, .wu_alpha = 0.90f, .seed = 0xBF58476D1CE4E5B9ULL },
        { .beam_width = 4u, .max_steps = 36u, .ngram_block_size = 2u, .wu_alpha = 0.50f, .seed = 0x94D049BB133111EBULL },
    };

    Hypothesis hyps[MAX_BEAM];
    XXH64_state_t xxh;
    XXH64_reset(&xxh, 0xC0DEC0DEULL);

    for (uint32_t c = 0; c < 4u; c++) {
        uint32_t count = beam_search_decode(ws, &configs[c], hyps, MAX_BEAM);
        XXH64_update(&xxh, &count, sizeof(count));

        for (uint32_t i = 0; i < count; i++) {
            if (!check_no_repeat_ngrams(hyps[i].tokens, hyps[i].length, configs[c].ngram_block_size)) {
                return 0xDEAD0100ULL + c;
            }
            XXH64_update(&xxh, &hyps[i].length, sizeof(hyps[i].length));
            XXH64_update(&xxh, &hyps[i].finished, sizeof(hyps[i].finished));
            XXH64_update(&xxh, hyps[i].tokens, hyps[i].length * sizeof(uint16_t));

            float sr = hyps[i].raw_logprob * 1000.0f;
            float sw = hyps[i].wu_score * 10000.0f;
            int32_t q_raw = (int32_t)(sr >= 0.0f ? sr + 0.5f : sr - 0.5f);
            int32_t q_wu = (int32_t)(sw >= 0.0f ? sw + 0.5f : sw - 0.5f);
            XXH64_update(&xxh, &q_raw, sizeof(q_raw));
            XXH64_update(&xxh, &q_wu, sizeof(q_wu));
        }
    }

    return (uint64_t)XXH64_digest(&xxh);
}
