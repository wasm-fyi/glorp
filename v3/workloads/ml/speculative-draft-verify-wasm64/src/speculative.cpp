#include "speculative.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace spec {

struct IdxProb {
    uint32_t idx;
    float prob;
};

static void sort_desc(IdxProb *arr, uint32_t n) {
    /* Insertion / shell sort for modest V (512) */
    for (uint32_t gap = n >> 1; gap > 0; gap >>= 1) {
        for (uint32_t i = gap; i < n; i++) {
            IdxProb tmp = arr[i];
            uint32_t j = i;
            while (j >= gap && arr[j - gap].prob < tmp.prob) {
                arr[j] = arr[j - gap];
                j -= gap;
            }
            arr[j] = tmp;
        }
    }
}

void logits_to_probs(const float *logits, uint32_t vocab_size, const SamplingConfig &cfg,
                     float *probs_out) {
    float inv_t = 1.0f / (cfg.temperature > 1e-4f ? cfg.temperature : 1e-4f);
    float max_l = logits[0] * inv_t;
    for (uint32_t i = 1; i < vocab_size; i++) {
        float v = logits[i] * inv_t;
        if (v > max_l) max_l = v;
    }

    float sum_exp = 0.0f;
    for (uint32_t i = 0; i < vocab_size; i++) {
        float e = expf(logits[i] * inv_t - max_l);
        probs_out[i] = e;
        sum_exp += e;
    }
    float inv_sum = 1.0f / (sum_exp > 1e-20f ? sum_exp : 1.0f);
    for (uint32_t i = 0; i < vocab_size; i++) probs_out[i] *= inv_sum;

    if ((cfg.top_k > 0 && cfg.top_k < vocab_size) || (cfg.top_p > 0.0f && cfg.top_p < 1.0f)) {
        IdxProb *items = static_cast<IdxProb *>(glorp_malloc(vocab_size * sizeof(IdxProb)));
        if (!items) return;
        for (uint32_t i = 0; i < vocab_size; i++) {
            items[i].idx = i;
            items[i].prob = probs_out[i];
            probs_out[i] = 0.0f;
        }
        sort_desc(items, vocab_size);

        uint32_t limit = (cfg.top_k > 0 && cfg.top_k < vocab_size) ? cfg.top_k : vocab_size;
        float cum = 0.0f;
        uint32_t kept = 0;
        for (uint32_t i = 0; i < limit; i++) {
            probs_out[items[i].idx] = items[i].prob;
            cum += items[i].prob;
            kept++;
            if (cfg.top_p > 0.0f && cfg.top_p < 1.0f && cum >= cfg.top_p) break;
        }
        float renorm = (cum > 1e-20f) ? (1.0f / cum) : 1.0f;
        for (uint32_t i = 0; i < kept; i++) {
            probs_out[items[i].idx] *= renorm;
        }
        glorp_free(items);
    }
}

uint32_t compute_residual_dist(const float *p_target, const float *q_draft, uint32_t vocab_size,
                               float *residual_out, float *residual_mass_out) {
    float mass = 0.0f;
    for (uint32_t i = 0; i < vocab_size; i++) {
        float diff = p_target[i] - q_draft[i];
        float pos = diff > 0.0f ? diff : 0.0f;
        residual_out[i] = pos;
        mass += pos;
    }
    *residual_mass_out = mass;
    if (mass <= 1e-12f) {
        /* Target == Draft everywhere; fall back to target distribution */
        for (uint32_t i = 0; i < vocab_size; i++) residual_out[i] = p_target[i];
        return 0;
    }
    float inv_m = 1.0f / mass;
    for (uint32_t i = 0; i < vocab_size; i++) {
        residual_out[i] *= inv_m;
    }
    return 1;
}

uint32_t sample_categorical(const float *probs, uint32_t vocab_size, float u) {
    float cdf = 0.0f;
    for (uint32_t i = 0; i < vocab_size; i++) {
        cdf += probs[i];
        if (u < cdf) return i;
    }
    return vocab_size - 1u;
}

uint32_t verify_speculative_step(const float *p_target_seq, const float *q_draft_seq,
                                 const uint32_t *draft_tokens, uint32_t gamma,
                                 uint32_t vocab_size, const float *uniforms,
                                 float bonus_u, uint32_t *emitted_out,
                                 float *residual_buf, VerifyStats &stats) {
    uint32_t n_accepted = 0;
    for (uint32_t t = 0; t < gamma; t++) {
        uint32_t tok = draft_tokens[t];
        float p_tok = p_target_seq[t * vocab_size + tok];
        float q_tok = q_draft_seq[t * vocab_size + tok];
        float ratio = (q_tok > 1e-12f) ? (p_tok / q_tok) : (p_tok > 0.0f ? 1.0f : 0.0f);
        if (ratio > 1.0f) ratio = 1.0f;

        if (uniforms[t] < ratio) {
            emitted_out[n_accepted++] = tok;
        } else {
            /* Rejection at position t: resample from normalized residual norm(max(0, p_t - q_t)) */
            float mass = 0.0f;
            compute_residual_dist(p_target_seq + t * vocab_size,
                                  q_draft_seq + t * vocab_size,
                                  vocab_size, residual_buf, &mass);
            stats.mean_residual_mass += mass;
            stats.rejections += 1u;
            emitted_out[n_accepted++] = sample_categorical(residual_buf, vocab_size, bonus_u);
            stats.accepted_draft_tokens += (n_accepted - 1u);
            stats.total_emitted_tokens += n_accepted;
            return n_accepted;
        }
    }

    /* All gamma draft tokens accepted -> sample bonus token from p_target[gamma] */
    const float *p_bonus = p_target_seq + gamma * vocab_size;
    emitted_out[n_accepted++] = sample_categorical(p_bonus, vocab_size, bonus_u);
    stats.accepted_draft_tokens += gamma;
    stats.total_emitted_tokens += n_accepted;
    return n_accepted;
}

bool verify_lossless_marginal_identity(const float *p_target, const float *q_draft,
                                       uint32_t vocab_size, float *residual_buf) {
    /*
     * Exact Leviathan et al. (2023) Theorem 1 check:
     *   P_spec(x) = q(x) * min(1, p(x)/q(x)) + (1 - beta) * p'(x) == p(x)
     * where beta = sum_y min(p(y), q(y)) and 1 - beta = sum_y max(0, p(y) - q(y)).
     */
    float beta = 0.0f;
    for (uint32_t i = 0; i < vocab_size; i++) {
        beta += (p_target[i] < q_draft[i]) ? p_target[i] : q_draft[i];
    }
    float res_mass = 0.0f;
    compute_residual_dist(p_target, q_draft, vocab_size, residual_buf, &res_mass);
    if (fabsf((1.0f - beta) - res_mass) > 1e-4f) return false;

    for (uint32_t i = 0; i < vocab_size; i++) {
        float min_pq = (p_target[i] < q_draft[i]) ? p_target[i] : q_draft[i];
        float p_spec = min_pq + (1.0f - beta) * residual_buf[i];
        if (fabsf(p_spec - p_target[i]) > 1e-5f) return false;
    }
    return true;
}

} // namespace spec
