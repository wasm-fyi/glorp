#include "beam.h"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

typedef struct {
    int32_t parent_node;
    uint16_t token;
    float raw_logprob;
    float wu_score;
} Candidate;

float wu_length_penalty(uint32_t length, float alpha) {
    if (alpha <= 0.0f) return 1.0f;
    return powf((5.0f + (float)length) / 6.0f, alpha);
}

BeamWorkspace *beam_ws_create(uint64_t seed) {
    BeamWorkspace *ws = (BeamWorkspace *)glorp_calloc(1, sizeof(BeamWorkspace));
    ws->nodes = (TrieNode *)glorp_calloc(MAX_TRIE_NODES, sizeof(TrieNode));
    ws->logits_buf = (float *)glorp_calloc(MAX_BEAM * VOCAB_SIZE, sizeof(float));
    ws->logprobs_buf = (float *)glorp_calloc(MAX_BEAM * VOCAB_SIZE, sizeof(float));
    ws->vocab_proj = (float *)glorp_calloc(VOCAB_SIZE * 4u, sizeof(float));

    uint64_t rng = seed;
    for (uint32_t v = 0; v < VOCAB_SIZE; v++) {
        for (uint32_t k = 0; k < 4u; k++) {
            uint64_t z = glorp_splitmix64(&rng);
            int32_t signed_val = (int32_t)(int16_t)(z >> 48);
            ws->vocab_proj[v * 4u + k] = (float)signed_val / 16384.0f;
        }
    }
    return ws;
}

static uint32_t extract_trie_path(const BeamWorkspace *ws, int32_t node_idx, uint16_t *out_tokens) {
    uint16_t rev[MAX_STEPS + 2];
    uint32_t len = 0;
    int32_t cur = node_idx;
    while (cur >= 0 && len < MAX_STEPS + 2) {
        rev[len++] = ws->nodes[cur].token;
        cur = ws->nodes[cur].parent;
    }
    for (uint32_t i = 0; i < len; i++) {
        out_tokens[i] = rev[len - 1u - i];
    }
    return len;
}

/* Compute next-token logits using SIMD128 context scoring + intentional cycle attractors
 * that exercise no-repeat n-gram blocking. */
static void compute_step_logits_simd(
    const BeamWorkspace *ws,
    const uint16_t *seq,
    uint32_t seq_len,
    uint32_t step,
    uint64_t seed,
    float *out_logits
) {
    uint16_t t1 = seq_len >= 1u ? seq[seq_len - 1u] : BOS_TOKEN;
    uint16_t t2 = seq_len >= 2u ? seq[seq_len - 2u] : BOS_TOKEN;
    uint16_t t3 = seq_len >= 3u ? seq[seq_len - 3u] : BOS_TOKEN;

    float c0 = cosf(0.17f * (float)t1 + 0.05f * (float)step);
    float c1 = sinf(0.23f * (float)t2 - 0.11f * (float)t1);
    float c2 = cosf(0.13f * (float)t3 + 0.07f * (float)(seed & 255u));
    float c3 = sinf(0.09f * (float)step + 0.19f * (float)((t1 ^ t2) & 63u));

    v128_t vc0 = wasm_f32x4_splat(c0);
    v128_t vc1 = wasm_f32x4_splat(c1);
    v128_t vc2 = wasm_f32x4_splat(c2);
    v128_t vc3 = wasm_f32x4_splat(c3);

    const float *p0 = ws->vocab_proj;
    for (uint32_t v = 0; v < VOCAB_SIZE; v += 4u) {
        /* Transpose-free 4-token scoring via packed AoS -> 4 dot products */
        v128_t r0 = wasm_v128_load(&p0[(v + 0u) * 4u]);
        v128_t r1 = wasm_v128_load(&p0[(v + 1u) * 4u]);
        v128_t r2 = wasm_v128_load(&p0[(v + 2u) * 4u]);
        v128_t r3 = wasm_v128_load(&p0[(v + 3u) * 4u]);

        /* 4x4 transpose in SIMD128 registers */
        v128_t t01_lo = wasm_i32x4_shuffle(r0, r1, 0, 4, 1, 5);
        v128_t t23_lo = wasm_i32x4_shuffle(r2, r3, 0, 4, 1, 5);
        v128_t t01_hi = wasm_i32x4_shuffle(r0, r1, 2, 6, 3, 7);
        v128_t t23_hi = wasm_i32x4_shuffle(r2, r3, 2, 6, 3, 7);

        v128_t col0 = wasm_i32x4_shuffle(t01_lo, t23_lo, 0, 1, 4, 5);
        v128_t col1 = wasm_i32x4_shuffle(t01_lo, t23_lo, 2, 3, 6, 7);
        v128_t col2 = wasm_i32x4_shuffle(t01_hi, t23_hi, 0, 1, 4, 5);
        v128_t col3 = wasm_i32x4_shuffle(t01_hi, t23_hi, 2, 3, 6, 7);

        v128_t acc = wasm_f32x4_mul(col0, vc0);
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(col1, vc1));
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(col2, vc2));
        acc = wasm_f32x4_add(acc, wasm_f32x4_mul(col3, vc3));
        wasm_v128_store(&out_logits[v], acc);
    }

    /* Strong bigram/trigram transition peaks + periodic phrase attractors */
    uint32_t next_a = ((uint32_t)t1 * 37u + (uint32_t)t2 * 13u + 11u) % (VOCAB_SIZE - 4u) + 3u;
    uint32_t next_b = ((uint32_t)t1 * 17u + 29u) % (VOCAB_SIZE - 4u) + 3u;
    uint32_t next_c = ((uint32_t)t1 + 1u) % 16u + 16u; /* Small closed loop in [16..31] */
    out_logits[next_a] += 2.85f;
    out_logits[next_b] += 2.40f;
    out_logits[next_c] += 2.65f;

    /* Never re-emit BOS, and calibrate EOS probability ramping with step */
    out_logits[0] = -1e30f;
    out_logits[BOS_TOKEN] = -1e30f;
    out_logits[EOS_TOKEN] = (step < 8u) ? -1e30f : (-2.2f + 0.14f * (float)step);
}

static void log_softmax_simd(const float *logits, float *logprobs, uint32_t n) {
    v128_t vmax = wasm_v128_load(&logits[0]);
    for (uint32_t i = 4u; i < n; i += 4u) {
        v128_t v = wasm_v128_load(&logits[i]);
        vmax = wasm_f32x4_max(vmax, v);
    }
    /* Horizontal max */
    v128_t shuf = wasm_i32x4_shuffle(vmax, vmax, 2, 3, 0, 1);
    vmax = wasm_f32x4_max(vmax, shuf);
    shuf = wasm_i32x4_shuffle(vmax, vmax, 1, 0, 3, 2);
    vmax = wasm_f32x4_max(vmax, shuf);
    float m = wasm_f32x4_extract_lane(vmax, 0);

    float sum = 0.0f;
    for (uint32_t i = 0; i < n; i++) {
        float diff = logits[i] - m;
        float e = (diff < -60.0f) ? 0.0f : expf(diff);
        logprobs[i] = diff;
        sum += e;
    }
    float log_sum = logf(sum + 1e-12f);
    v128_t vls = wasm_f32x4_splat(log_sum);
    for (uint32_t i = 0; i < n; i += 4u) {
        v128_t lp = wasm_v128_load(&logprobs[i]);
        lp = wasm_f32x4_sub(lp, vls);
        wasm_v128_store(&logprobs[i], lp);
    }
}

static void apply_ngram_block(
    const uint16_t *seq,
    uint32_t seq_len,
    uint32_t n,
    float *logits
) {
    if (n < 2u || seq_len < n) return;
    uint32_t prefix_len = n - 1u;
    const uint16_t *cur_suffix = &seq[seq_len - prefix_len];

    for (uint32_t i = 0; i + prefix_len < seq_len; i++) {
        int match = 1;
        for (uint32_t k = 0; k < prefix_len; k++) {
            if (seq[i + k] != cur_suffix[k]) {
                match = 0;
                break;
            }
        }
        if (match) {
            uint16_t banned = seq[i + prefix_len];
            if (banned < VOCAB_SIZE && banned != EOS_TOKEN) {
                logits[banned] = -1e30f;
            }
        }
    }
}

int check_no_repeat_ngrams(const uint16_t *tokens, uint32_t length, uint32_t n) {
    if (n < 2u || length < n) return 1;
    for (uint32_t i = 0; i + n <= length; i++) {
        for (uint32_t j = i + 1u; j + n <= length; j++) {
            int same = 1;
            for (uint32_t k = 0; k < n; k++) {
                if (tokens[i + k] != tokens[j + k]) {
                    same = 0;
                    break;
                }
            }
            if (same) return 0;
        }
    }
    return 1;
}

static void sort_hypotheses(Hypothesis *arr, uint32_t n) {
    for (uint32_t i = 1u; i < n; i++) {
        Hypothesis key = arr[i];
        int32_t j = (int32_t)i - 1;
        while (j >= 0 && arr[j].wu_score < key.wu_score) {
            arr[j + 1] = arr[j];
            j--;
        }
        arr[j + 1] = key;
    }
}

uint32_t beam_search_decode(
    BeamWorkspace *ws,
    const BeamConfig *cfg,
    Hypothesis *out_hyps,
    uint32_t max_out
) {
    uint32_t B = cfg->beam_width;
    if (B > MAX_BEAM) B = MAX_BEAM;
    uint32_t max_steps = cfg->max_steps;
    if (max_steps > MAX_STEPS) max_steps = MAX_STEPS;

    /* Reset prefix trie with BOS root */
    ws->num_nodes = 1u;
    ws->nodes[0].parent = -1;
    ws->nodes[0].token = BOS_TOKEN;
    ws->nodes[0].depth = 1u;
    ws->nodes[0].raw_logprob = 0.0f;
    ws->nodes[0].wu_score = 0.0f;

    ws->active_nodes[0] = 0;
    ws->num_active = 1u;
    ws->num_completed = 0u;

    uint16_t path_buf[MAX_STEPS + 2];
    Candidate cands[MAX_BEAM * MAX_BEAM * 2u];

    for (uint32_t step = 0; step < max_steps; step++) {
        if (ws->num_active == 0u) break;

        uint32_t num_cands = 0u;
        uint32_t top_per_beam = B * 2u;

        for (uint32_t b = 0; b < ws->num_active; b++) {
            int32_t node_idx = ws->active_nodes[b];
            uint32_t seq_len = extract_trie_path(ws, node_idx, path_buf);

            float *logits = &ws->logits_buf[b * VOCAB_SIZE];
            float *logprobs = &ws->logprobs_buf[b * VOCAB_SIZE];
            compute_step_logits_simd(ws, path_buf, seq_len, step, cfg->seed, logits);
            apply_ngram_block(path_buf, seq_len, cfg->ngram_block_size, logits);
            log_softmax_simd(logits, logprobs, VOCAB_SIZE);

            /* Select top-(2*B) tokens for this beam via partial insertion */
            uint16_t local_tok[MAX_BEAM * 2u];
            float local_lp[MAX_BEAM * 2u];
            uint32_t local_cnt = 0u;

            for (uint32_t v = 0; v < VOCAB_SIZE; v++) {
                float lp = logprobs[v];
                if (lp <= -1e20f) continue;
                if (local_cnt < top_per_beam || lp > local_lp[local_cnt - 1u]) {
                    uint32_t pos = (local_cnt < top_per_beam) ? local_cnt : (top_per_beam - 1u);
                    if (local_cnt < top_per_beam) local_cnt++;
                    while (pos > 0u && local_lp[pos - 1u] < lp) {
                        local_lp[pos] = local_lp[pos - 1u];
                        local_tok[pos] = local_tok[pos - 1u];
                        pos--;
                    }
                    local_lp[pos] = lp;
                    local_tok[pos] = (uint16_t)v;
                }
            }

            float parent_lp = ws->nodes[node_idx].raw_logprob;
            uint32_t next_len = seq_len + 1u;
            float penalty = wu_length_penalty(next_len, cfg->wu_alpha);

            for (uint32_t k = 0; k < local_cnt; k++) {
                float raw = parent_lp + local_lp[k];
                cands[num_cands].parent_node = node_idx;
                cands[num_cands].token = local_tok[k];
                cands[num_cands].raw_logprob = raw;
                cands[num_cands].wu_score = raw / penalty;
                num_cands++;
            }
        }

        /* Sort global candidates by Wu-penalized score descending */
        for (uint32_t i = 1u; i < num_cands; i++) {
            Candidate key = cands[i];
            int32_t j = (int32_t)i - 1;
            while (j >= 0 && cands[j].wu_score < key.wu_score) {
                cands[j + 1] = cands[j];
                j--;
            }
            cands[j + 1] = key;
        }

        uint32_t next_active = 0u;
        for (uint32_t i = 0; i < num_cands && next_active < B; i++) {
            if (cands[i].token == EOS_TOKEN) {
                /* Emit completed hypothesis if top-2B rank */
                if (i < B * 2u && ws->num_completed < MAX_COMPLETED) {
                    Hypothesis *h = &ws->completed[ws->num_completed++];
                    uint32_t plen = extract_trie_path(ws, cands[i].parent_node, h->tokens);
                    h->tokens[plen] = EOS_TOKEN;
                    h->length = (uint16_t)(plen + 1u);
                    h->raw_logprob = cands[i].raw_logprob;
                    h->wu_score = cands[i].wu_score;
                    h->finished = 1u;
                }
                continue;
            }
            if (ws->num_nodes >= MAX_TRIE_NODES) break;

            uint32_t nid = ws->num_nodes++;
            ws->nodes[nid].parent = cands[i].parent_node;
            ws->nodes[nid].token = cands[i].token;
            ws->nodes[nid].depth = ws->nodes[cands[i].parent_node].depth + 1u;
            ws->nodes[nid].raw_logprob = cands[i].raw_logprob;
            ws->nodes[nid].wu_score = cands[i].wu_score;
            ws->active_nodes[next_active++] = (int32_t)nid;
        }
        ws->num_active = next_active;

        /* Early stopping if enough completed hypotheses beat best active score */
        if (ws->num_completed >= B && ws->num_active > 0u) {
            sort_hypotheses(ws->completed, ws->num_completed);
            float worst_top_completed = ws->completed[B - 1u].wu_score;
            float best_active = ws->nodes[ws->active_nodes[0]].wu_score;
            if (worst_top_completed > best_active + 0.25f) {
                break;
            }
        }
    }

    /* Fall back to active hypotheses if fewer than B finished with EOS */
    for (uint32_t b = 0; b < ws->num_active && ws->num_completed < MAX_COMPLETED; b++) {
        int32_t nid = ws->active_nodes[b];
        Hypothesis *h = &ws->completed[ws->num_completed++];
        uint32_t len = extract_trie_path(ws, nid, h->tokens);
        h->length = (uint16_t)len;
        h->raw_logprob = ws->nodes[nid].raw_logprob;
        h->wu_score = ws->nodes[nid].wu_score;
        h->finished = 0u;
    }

    sort_hypotheses(ws->completed, ws->num_completed);
    uint32_t ret = ws->num_completed < max_out ? ws->num_completed : max_out;
    for (uint32_t i = 0; i < ret; i++) {
        out_hyps[i] = ws->completed[i];
    }
    return ret;
}
