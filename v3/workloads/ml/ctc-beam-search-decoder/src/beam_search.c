#include "ctc.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

float log_sum_exp(float a, float b) {
    if (a <= CTC_NEG_INF * 0.5f) return b;
    if (b <= CTC_NEG_INF * 0.5f) return a;
    float m = (a > b) ? a : b;
    float d = (a > b) ? (b - a) : (a - b);
    if (d < -30.0f) return m;
    return m + logf(1.0f + expf(d));
}

void compute_frame_log_softmax(AcousticSeq *seq) {
    const v128_t one_v = wasm_f32x4_splat(1.0f);
    for (int32_t t = 0; t < seq->T; t++) {
        const float *src = &seq->logits[t * CTC_VOCAB];
        float *dst = &seq->log_probs[t * CTC_VOCAB];

        // 1. Find frame max using relaxed_laneselect across CTC_VOCAB=32 (8 v128 vectors)
        v128_t max_v = wasm_v128_load(&src[0]);
        for (int v = 4; v < CTC_VOCAB; v += 4) {
            v128_t x = wasm_v128_load(&src[v]);
            v128_t gt = wasm_f32x4_gt(x, max_v);
            max_v = wasm_i32x4_relaxed_laneselect(x, max_v, gt);
        }
        float m0 = wasm_f32x4_extract_lane(max_v, 0);
        float m1 = wasm_f32x4_extract_lane(max_v, 1);
        float m2 = wasm_f32x4_extract_lane(max_v, 2);
        float m3 = wasm_f32x4_extract_lane(max_v, 3);
        float max_val = (m0 > m1) ? m0 : m1;
        if (m2 > max_val) max_val = m2;
        if (m3 > max_val) max_val = m3;

        // 2. Compute exp(x - max_val) and accumulate via f32x4.relaxed_madd
        float exps[CTC_VOCAB];
        for (int v = 0; v < CTC_VOCAB; v++) {
            exps[v] = expf(src[v] - max_val);
        }
        v128_t sum_v = wasm_f32x4_splat(0.0f);
        for (int v = 0; v < CTC_VOCAB; v += 4) {
            v128_t ev = wasm_v128_load(&exps[v]);
            sum_v = wasm_f32x4_relaxed_madd(ev, one_v, sum_v);
        }
        float sum_exp = wasm_f32x4_extract_lane(sum_v, 0) +
                        wasm_f32x4_extract_lane(sum_v, 1) +
                        wasm_f32x4_extract_lane(sum_v, 2) +
                        wasm_f32x4_extract_lane(sum_v, 3);
        float offset = max_val + logf(sum_exp);
        v128_t off_v = wasm_f32x4_splat(offset);
        for (int v = 0; v < CTC_VOCAB; v += 4) {
            v128_t x = wasm_v128_load(&src[v]);
            wasm_v128_store(&dst[v], wasm_f32x4_sub(x, off_v));
        }
    }
}

float ctc_greedy_score(const AcousticSeq *seq) {
    float score = 0.0f;
    for (int32_t t = 0; t < seq->T; t++) {
        const float *lp = &seq->log_probs[t * CTC_VOCAB];
        float best = lp[0];
        for (int v = 1; v < CTC_VOCAB; v++) {
            if (lp[v] > best) best = lp[v];
        }
        score += best;
    }
    return score;
}

static int cmp_hyp_desc(const void *a, const void *b) {
    const BeamHyp *ha = (const BeamHyp *)a;
    const BeamHyp *hb = (const BeamHyp *)b;
    if (ha->combined > hb->combined) return -1;
    if (ha->combined < hb->combined) return 1;
    return (ha->node_idx < hb->node_idx) ? -1 : (ha->node_idx > hb->node_idx ? 1 : 0);
}

typedef struct {
    int32_t sym;
    float lp;
} SymCand;

static int cmp_sym_desc(const void *a, const void *b) {
    const SymCand *sa = (const SymCand *)a;
    const SymCand *sb = (const SymCand *)b;
    if (sa->lp > sb->lp) return -1;
    if (sa->lp < sb->lp) return 1;
    return (sa->sym < sb->sym) ? -1 : 1;
}

CtcDecodeResult ctc_prefix_beam_search(
    const AcousticSeq *seq,
    const CharLm *lm,
    int32_t beam_width,
    int32_t top_k,
    float lm_weight
) {
    PrefixTrie *trie = trie_create(seq->T * beam_width * (top_k + 2) + 256);
    HypArena *cur = hyp_arena_create(beam_width * (top_k + 4) + 64);
    HypArena *nxt = hyp_arena_create(beam_width * (top_k + 4) + 64);

    // Initialize with empty prefix at t=0
    hyp_arena_add(cur, 0, 0.0f, CTC_NEG_INF, 0.0f, lm_weight);

    uint32_t total_merges = 0;
    SymCand cands[CTC_VOCAB];

    for (int32_t t = 0; t < seq->T; t++) {
        const float *lp = &seq->log_probs[t * CTC_VOCAB];
        float blank_lp = lp[CTC_BLANK];

        int32_t nc = 0;
        for (int32_t s = 1; s < CTC_VOCAB; s++) {
            cands[nc++] = (SymCand){s, lp[s]};
        }
        qsort(cands, (size_t)nc, sizeof(SymCand), cmp_sym_desc);
        int32_t k_lim = (top_k < nc) ? top_k : nc;
        float cutoff = cands[0].lp - 8.5f;

        hyp_arena_reset(nxt);
        int32_t active = (beam_width < cur->count) ? beam_width : cur->count;

        for (int32_t bi = 0; bi < active; bi++) {
            BeamHyp h = cur->hyps[bi];
            int32_t nid = h.node_idx;
            uint8_t last_ch = trie->nodes[nid].ch;

            // 1. Blank transition stays at same prefix
            hyp_arena_add(nxt, nid, h.p_total + blank_lp, CTC_NEG_INF, h.lm_score, lm_weight);

            // 2. Non-blank character transitions
            for (int32_t ci = 0; ci < k_lim; ci++) {
                int32_t sym = cands[ci].sym;
                float slp = cands[ci].lp;
                if (slp < cutoff) break;

                if ((uint8_t)sym == last_ch && nid != 0) {
                    // Case A: Collapse repeated symbol without blank -> stays on `nid`
                    hyp_arena_add(nxt, nid, CTC_NEG_INF, h.p_non_blank + slp, h.lm_score, lm_weight);
                    // Case B: Emit repeated symbol after blank -> extends prefix `nid + sym`
                    if (h.p_blank > CTC_NEG_INF * 0.5f) {
                        int32_t child = trie_get_or_insert(trie, nid, (uint8_t)sym);
                        float child_lm = h.lm_score + lm->lm_bigram[last_ch][sym];
                        hyp_arena_add(nxt, child, CTC_NEG_INF, h.p_blank + slp, child_lm, lm_weight);
                    }
                } else {
                    // New character extends prefix `nid + sym` from total prob
                    int32_t child = trie_get_or_insert(trie, nid, (uint8_t)sym);
                    float child_lm = h.lm_score + lm->lm_bigram[last_ch][sym];
                    hyp_arena_add(nxt, child, CTC_NEG_INF, h.p_total + slp, child_lm, lm_weight);
                }
            }
        }

        total_merges += nxt->merges;
        if (nxt->count > 1) {
            qsort(nxt->hyps, (size_t)nxt->count, sizeof(BeamHyp), cmp_hyp_desc);
        }
        if (nxt->count > beam_width) {
            nxt->count = beam_width;
        }

        HypArena *tmp = cur;
        cur = nxt;
        nxt = tmp;
    }

    BeamHyp best = cur->hyps[0];
    CtcDecodeResult res;
    memset(&res, 0, sizeof(res));
    trie_extract_text(trie, best.node_idx, res.text, &res.len);
    res.beam_acoustic_score = best.p_total;
    res.beam_total_score = best.combined;
    res.greedy_score = ctc_greedy_score(seq);
    res.merges = total_merges;
    res.trie_nodes = trie->count;
    res.prefix_hash = trie->nodes[best.node_idx].hash;
    return res;
}
