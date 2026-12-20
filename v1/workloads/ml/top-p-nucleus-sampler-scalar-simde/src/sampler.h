#ifndef SAMPLER_H
#define SAMPLER_H

#include <stdint.h>
#include <stddef.h>

#define VOCAB_SIZE 32000u
#define MAX_HISTORY 64u

typedef struct {
    float prob;
    uint32_t token_id;
} SamplerCandidate;

typedef struct {
    float temperature;
    uint32_t top_k;
    float top_p;
    float min_p;
    float repeat_penalty;
    float freq_penalty;
    float presence_penalty;
} SamplerConfig;

typedef struct {
    uint32_t sampled_token;
    uint32_t minp_survivors;
    uint32_t nucleus_count;
    float top_prob;
    float nucleus_mass;
} SampleOutcome;

SampleOutcome sample_logits_step(
    float *logits,
    float *probs,
    SamplerCandidate *cands,
    const uint16_t *token_counts,
    const SamplerConfig *cfg,
    uint64_t *rng_state
);

#endif
