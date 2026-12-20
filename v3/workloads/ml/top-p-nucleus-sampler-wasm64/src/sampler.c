#include "sampler.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static inline void swap_cand(SamplerCandidate *a, SamplerCandidate *b) {
    SamplerCandidate tmp = *a;
    *a = *b;
    *b = tmp;
}

/* Sift down min-heap of SamplerCandidate ordered by prob ascending (min at root) */
static void minheap_sift_down(SamplerCandidate *heap, uint32_t n, uint32_t idx) {
    while (1) {
        uint32_t smallest = idx;
        uint32_t left = 2u * idx + 1u;
        uint32_t right = 2u * idx + 2u;
        if (left < n && heap[left].prob < heap[smallest].prob) smallest = left;
        if (right < n && heap[right].prob < heap[smallest].prob) smallest = right;
        if (smallest == idx) break;
        swap_cand(&heap[idx], &heap[smallest]);
        idx = smallest;
    }
}

/* Sort candidates descending by (prob, -token_id) */
static void sort_desc(SamplerCandidate *arr, uint32_t n) {
    for (uint32_t i = 1; i < n; i++) {
        SamplerCandidate key = arr[i];
        int32_t j = (int32_t)i - 1;
        while (j >= 0 && (arr[j].prob < key.prob ||
               (arr[j].prob == key.prob && arr[j].token_id > key.token_id))) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

SampleOutcome sample_logits_step(
    float *logits,
    float *probs,
    SamplerCandidate *cands,
    const uint16_t *token_counts,
    const SamplerConfig *cfg,
    uint64_t *rng_state
) {
    /* 1. Apply repetition, frequency, and presence penalties */
    for (uint32_t i = 0; i < VOCAB_SIZE; i++) {
        uint16_t cnt = token_counts[i];
        if (cnt > 0) {
            float l = logits[i];
            l = (l > 0.0f) ? (l / cfg->repeat_penalty) : (l * cfg->repeat_penalty);
            l -= cfg->freq_penalty * (float)cnt + cfg->presence_penalty;
            logits[i] = l;
        }
    }

    /* 2. Temperature scaling + SIMD128 max-logit reduction */
    float inv_temp = (cfg->temperature > 1e-4f) ? (1.0f / cfg->temperature) : 1.0f;
    v128_t v_inv_temp = wasm_f32x4_splat(inv_temp);
    v128_t v_max = wasm_f32x4_splat(-1e30f);

    for (uint32_t i = 0; i < VOCAB_SIZE; i += 4) {
        v128_t v = wasm_v128_load(&logits[i]);
        v = wasm_f32x4_mul(v, v_inv_temp);
        wasm_v128_store(&logits[i], v);
        v_max = wasm_f32x4_max(v_max, v);
    }
    float max_logit = wasm_f32x4_extract_lane(v_max, 0);
    float m1 = wasm_f32x4_extract_lane(v_max, 1);
    float m2 = wasm_f32x4_extract_lane(v_max, 2);
    float m3 = wasm_f32x4_extract_lane(v_max, 3);
    if (m1 > max_logit) max_logit = m1;
    if (m2 > max_logit) max_logit = m2;
    if (m3 > max_logit) max_logit = m3;

    /* 3. Numerically stable softmax */
    float sum_exp = 0.0f;
    for (uint32_t i = 0; i < VOCAB_SIZE; i++) {
        float diff = logits[i] - max_logit;
        float e = (diff < -24.0f) ? 0.0f : expf(diff);
        probs[i] = e;
        sum_exp += e;
    }
    float inv_sum = 1.0f / (sum_exp + 1e-12f);
    v128_t v_inv_sum = wasm_f32x4_splat(inv_sum);
    for (uint32_t i = 0; i < VOCAB_SIZE; i += 4) {
        v128_t vp = wasm_f32x4_mul(wasm_v128_load(&probs[i]), v_inv_sum);
        wasm_v128_store(&probs[i], vp);
    }

    float max_prob = inv_sum; /* exp(0) * inv_sum = max_prob */
    float min_p_thresh = cfg->min_p * max_prob;

    /* 4. Min-P filtering + Top-K min-heap partial selection */
    uint32_t k_limit = (cfg->top_k > 0u && cfg->top_k < VOCAB_SIZE) ? cfg->top_k : 256u;
    uint32_t minp_survivors = 0;
    uint32_t heap_size = 0;

    for (uint32_t i = 0; i < VOCAB_SIZE; i++) {
        float p = probs[i];
        if (p < min_p_thresh) continue;
        minp_survivors++;

        if (heap_size < k_limit) {
            cands[heap_size].prob = p;
            cands[heap_size].token_id = i;
            heap_size++;
            if (heap_size == k_limit) {
                for (int32_t h = (int32_t)(k_limit / 2u) - 1; h >= 0; h--) {
                    minheap_sift_down(cands, heap_size, (uint32_t)h);
                }
            }
        } else if (p > cands[0].prob) {
            cands[0].prob = p;
            cands[0].token_id = i;
            minheap_sift_down(cands, heap_size, 0u);
        }
    }

    if (heap_size == 0) {
        /* Fallback: pick argmax token */
        uint32_t best_id = 0;
        float best_p = probs[0];
        for (uint32_t i = 1; i < VOCAB_SIZE; i++) {
            if (probs[i] > best_p) {
                best_p = probs[i];
                best_id = i;
            }
        }
        SampleOutcome out = { best_id, 1u, 1u, best_p, best_p };
        return out;
    }

    /* 5. Sort Top-K survivors descending and apply Top-P nucleus CDF truncation */
    sort_desc(cands, heap_size);

    float cdf = 0.0f;
    uint32_t nucleus_count = 0;
    for (uint32_t i = 0; i < heap_size; i++) {
        cdf += cands[i].prob;
        nucleus_count++;
        if (cdf >= cfg->top_p && nucleus_count >= 1u) {
            break;
        }
    }

    /* 6. Categorical draw inside nucleus */
    float u = (float)((uint32_t)(glorp_splitmix64(rng_state) >> 40)) / 16777216.0f;
    float target = u * cdf;
    float run = 0.0f;
    uint32_t chosen = cands[nucleus_count - 1u].token_id;
    for (uint32_t i = 0; i < nucleus_count; i++) {
        run += cands[i].prob;
        if (run >= target) {
            chosen = cands[i].token_id;
            break;
        }
    }

    SampleOutcome out = {
        chosen,
        minp_survivors,
        nucleus_count,
        cands[0].prob,
        cdf
    };
    return out;
}
