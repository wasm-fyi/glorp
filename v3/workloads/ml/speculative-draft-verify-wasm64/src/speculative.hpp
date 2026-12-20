#pragma once
#include <stdint.h>

namespace spec {

struct SamplingConfig {
    float temperature;
    uint32_t top_k;
    float top_p;
};

struct VerifyStats {
    uint32_t accepted_draft_tokens;
    uint32_t total_emitted_tokens;
    uint32_t rejections;
    float mean_residual_mass;
};

void logits_to_probs(const float *logits, uint32_t vocab_size, const SamplingConfig &cfg,
                     float *probs_out);

uint32_t compute_residual_dist(const float *p_target, const float *q_draft, uint32_t vocab_size,
                               float *residual_out, float *residual_mass_out);

uint32_t sample_categorical(const float *probs, uint32_t vocab_size, float u);

uint32_t verify_speculative_step(const float *p_target_seq, const float *q_draft_seq,
                                 const uint32_t *draft_tokens, uint32_t gamma,
                                 uint32_t vocab_size, const float *uniforms,
                                 float bonus_u, uint32_t *emitted_out,
                                 float *residual_buf, VerifyStats &stats);

bool verify_lossless_marginal_identity(const float *p_target, const float *q_draft,
                                       uint32_t vocab_size, float *residual_buf);

} // namespace spec
