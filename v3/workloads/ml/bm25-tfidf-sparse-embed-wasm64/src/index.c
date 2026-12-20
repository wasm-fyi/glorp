#include "index.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <string.h>

typedef struct TempPosting {
    uint32_t doc_id;
    uint8_t tf;
    uint8_t impact;
} TempPosting;

typedef struct TermAccum {
    uint32_t count;
    uint32_t cap;
    TempPosting *items;
} TermAccum;

static void append_posting(TermAccum *acc, uint32_t doc_id, uint8_t tf, uint8_t impact) {
    if (acc->count == acc->cap) {
        uint32_t new_cap = acc->cap == 0 ? 16u : acc->cap * 2u;
        TempPosting *next = (TempPosting *)glorp_realloc(acc->items, new_cap * sizeof(TempPosting));
        acc->items = next;
        acc->cap = new_cap;
    }
    acc->items[acc->count].doc_id = doc_id;
    acc->items[acc->count].tf = tf;
    acc->items[acc->count].impact = impact;
    acc->count++;
}

SparseIndex *build_synthetic_sparse_index(uint64_t seed) {
    SparseIndex *idx = (SparseIndex *)glorp_calloc(1, sizeof(SparseIndex));
    idx->num_docs = NUM_DOCS;
    idx->vocab_size = VOCAB_SIZE;
    idx->doc_norm_k = (float *)glorp_calloc(NUM_DOCS, sizeof(float));
    idx->lists = (PostingList *)glorp_calloc(VOCAB_SIZE, sizeof(PostingList));

    TermAccum *accums = (TermAccum *)glorp_calloc(VOCAB_SIZE, sizeof(TermAccum));
    uint32_t *doc_lens = (uint32_t *)glorp_calloc(NUM_DOCS, sizeof(uint32_t));
    uint8_t seen_term[VOCAB_SIZE];
    uint64_t rng = seed;
    uint64_t total_len = 0;

    for (uint32_t doc = 0; doc < NUM_DOCS; doc++) {
        memset(seen_term, 0, sizeof(seen_term));
        uint32_t topic = (uint32_t)(glorp_splitmix64(&rng) % NUM_TOPICS);
        uint32_t subtopic = (topic + 1u + (uint32_t)(glorp_splitmix64(&rng) % 3u)) % NUM_TOPICS;
        uint32_t n_terms = 20u + (uint32_t)(glorp_splitmix64(&rng) % 24u);
        uint32_t dl = 0;

        for (uint32_t t = 0; t < n_terms; t++) {
            uint64_t r = glorp_splitmix64(&rng);
            uint32_t term_id;
            if ((r & 7u) < 5u) {
                /* In-topic core + SPLADE lexical expansion terms */
                uint32_t band = (r & 1u) ? topic : subtopic;
                uint32_t local = (uint32_t)((r >> 8) % (VOCAB_SIZE / NUM_TOPICS));
                term_id = band * (VOCAB_SIZE / NUM_TOPICS) + local;
            } else {
                /* Zipf-like common background terms biased to lower IDs */
                uint32_t u = (uint32_t)((r >> 12) & 0xFFFFu);
                term_id = (u * u) >> 22;
                if (term_id >= VOCAB_SIZE) term_id = VOCAB_SIZE - 1u;
            }

            if (seen_term[term_id]) continue;
            seen_term[term_id] = 1;

            /* Deterministic hash mix with xxHash for lexical weight modulation */
            uint64_t pair_key = ((uint64_t)doc << 32) | (uint64_t)term_id;
            uint64_t xh = XXH64(&pair_key, sizeof(pair_key), seed);
            uint8_t tf = (uint8_t)(1u + (uint32_t)(xh % 7u));
            /* Quantized SPLADE impact: log(1 + activation) scaled to [12, 255] */
            float raw_act = 0.6f * (float)tf + 0.15f * (float)((xh >> 8) & 15u);
            float splade_w = logf(1.0f + raw_act) * 78.0f;
            uint32_t q = (uint32_t)(splade_w + 0.5f);
            if (q < 12u) q = 12u;
            if (q > 255u) q = 255u;

            append_posting(&accums[term_id], doc, tf, (uint8_t)q);
            dl += tf;
        }
        doc_lens[doc] = dl;
        total_len += dl;
    }

    float avg_dl = (float)total_len / (float)NUM_DOCS;
    idx->avg_doc_len = avg_dl;
    const float k1 = 1.2f;
    const float b = 0.75f;
    for (uint32_t doc = 0; doc < NUM_DOCS; doc++) {
        idx->doc_norm_k[doc] = k1 * (1.0f - b + b * ((float)doc_lens[doc] / avg_dl));
    }

    for (uint32_t term = 0; term < VOCAB_SIZE; term++) {
        TermAccum *a = &accums[term];
        PostingList *pl = &idx->lists[term];
        pl->df = a->count;
        if (a->count == 0) continue;

        pl->idf = logf(1.0f + ((float)NUM_DOCS - (float)a->count + 0.5f) / ((float)a->count + 0.5f));
        uint32_t nb = (a->count + BLOCK_SIZE - 1u) / BLOCK_SIZE;
        pl->num_blocks = nb;
        pl->blocks = (PostingBlock *)glorp_calloc(nb, sizeof(PostingBlock));

        float list_max_bm25 = 0.0f;
        float list_max_splade = 0.0f;

        for (uint32_t bi = 0; bi < nb; bi++) {
            PostingBlock *blk = &pl->blocks[bi];
            uint32_t start = bi * BLOCK_SIZE;
            uint32_t end = start + BLOCK_SIZE;
            if (end > a->count) end = a->count;
            blk->count = (uint16_t)(end - start);

            float bmax_bm25 = 0.0f;
            float bmax_splade = 0.0f;
            for (uint32_t j = 0; j < blk->count; j++) {
                TempPosting tp = a->items[start + j];
                blk->doc_ids[j] = tp.doc_id;
                blk->impacts[j] = tp.impact;
                blk->tfs[j] = tp.tf;
                blk->max_doc_id = tp.doc_id;

                float tf_f = (float)tp.tf;
                float bm25_s = pl->idf * (tf_f * (k1 + 1.0f)) / (tf_f + idx->doc_norm_k[tp.doc_id]);
                float sp_s = ((float)tp.impact / 255.0f) * (0.4f + 0.6f * pl->idf);
                if (bm25_s > bmax_bm25) bmax_bm25 = bm25_s;
                if (sp_s > bmax_splade) bmax_splade = sp_s;
            }
            blk->block_max_bm25 = bmax_bm25;
            blk->block_max_splade = bmax_splade;
            if (bmax_bm25 > list_max_bm25) list_max_bm25 = bmax_bm25;
            if (bmax_splade > list_max_splade) list_max_splade = bmax_splade;
        }
        pl->list_max_bm25 = list_max_bm25;
        pl->list_max_splade = list_max_splade;
    }

    return idx;
}
