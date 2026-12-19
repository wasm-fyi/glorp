#include "glorp_shim.h"
#include "index.h"
#include "scorer.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

static void build_query(uint32_t q_idx, SparseQuery *out_q) {
    uint64_t rng = 0x53504c4144450000ULL ^ ((uint64_t)q_idx * 0x9e3779b97f4a7c15ULL);
    uint32_t topic = q_idx % NUM_TOPICS;
    uint32_t n_terms = 10u + (uint32_t)(glorp_splitmix64(&rng) % 10u);
    if (n_terms > MAX_QUERY_TERMS) n_terms = MAX_QUERY_TERMS;

    uint8_t used[VOCAB_SIZE];
    memset(used, 0, sizeof(used));
    out_q->num_terms = 0;

    for (uint32_t i = 0; i < n_terms; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        uint32_t tid;
        if ((r & 3u) != 0u) {
            tid = topic * (VOCAB_SIZE / NUM_TOPICS) + (uint32_t)((r >> 8) % (VOCAB_SIZE / NUM_TOPICS));
        } else {
            tid = (uint32_t)((r >> 16) % VOCAB_SIZE);
        }
        if (used[tid]) continue;
        used[tid] = 1;
        out_q->terms[out_q->num_terms].term_id = tid;
        out_q->terms[out_q->num_terms].weight = 0.35f + 0.12f * (float)(r & 15u);
        out_q->num_terms++;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    SparseIndex *idx = build_synthetic_sparse_index(0x424d323520260005ULL);
    if (!idx) return 0xDEAD0001ULL;

    XXH64_state_t *hasher = XXH64_createState();
    XXH64_reset(hasher, 0x1122334455667788ULL);

    uint64_t total_skipped = 0;
    uint64_t total_scored = 0;

    for (uint32_t qi = 0; qi < 48u; qi++) {
        SparseQuery q;
        build_query(qi, &q);

        for (int m = 0; m < 2; m++) {
            ScoreMode mode = (m == 0) ? MODE_BM25 : MODE_SPLADE;
            QueryStats stats;
            score_query_bmw(idx, &q, mode, &stats);
            total_skipped += stats.blocks_skipped;
            total_scored += stats.postings_scored;

            /* Cross-check BMW vs exhaustive scoring on first 10 queries */
            if (qi < 10u) {
                ScoredDoc ref_topk[TOP_K];
                uint32_t ref_count = 0;
                score_query_exhaustive(idx, &q, mode, ref_topk, &ref_count);
                if (ref_count != stats.result_count) {
                    return 0xDEAD0002ULL;
                }
                for (uint32_t k = 0; k < ref_count; k++) {
                    if (ref_topk[k].doc_id != stats.topk[k].doc_id ||
                        fabsf(ref_topk[k].score - stats.topk[k].score) > 1e-4f) {
                        return 0xDEAD0003ULL;
                    }
                }
            }

            XXH64_update(hasher, &stats.result_count, sizeof(stats.result_count));
            for (uint32_t k = 0; k < stats.result_count; k++) {
                XXH64_update(hasher, &stats.topk[k].doc_id, sizeof(uint32_t));
                uint32_t qscore = (uint32_t)(stats.topk[k].score * 10000.0f + 0.5f);
                XXH64_update(hasher, &qscore, sizeof(uint32_t));
            }
        }
    }

    if (total_skipped == 0 || total_scored == 0) {
        return 0xDEAD0004ULL;
    }
    XXH64_update(hasher, &total_skipped, sizeof(total_skipped));
    XXH64_update(hasher, &total_scored, sizeof(total_scored));

    return XXH64_digest(hasher);
}
