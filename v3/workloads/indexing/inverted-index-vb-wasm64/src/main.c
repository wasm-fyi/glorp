#include "index.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static uint64_t f64_bits(double v) {
    uint64_t u;
    memcpy(&u, &v, sizeof(u));
    return u;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    InvertedIndex *idx = (InvertedIndex *)glorp_malloc(sizeof(InvertedIndex));
    if (!idx) return 0;

    build_inverted_index(idx);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, (uint64_t)idx->term_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)idx->blob_used);
    h = glorp_fnv1a64_u64(h, XXH64(idx->blob_arena, idx->blob_used, 0x12345678ULL));

    uint64_t rng = 0x57414E4451554552ULL;
    uint32_t total_wand_scored = 0;
    uint32_t total_daat_scored = 0;

    for (uint32_t q = 0; q < 32; q++) {
        uint32_t n_terms = 2u + (q % 5u);
        const TermEntry *qterms[MAX_QUERY_TERMS];
        uint8_t used[VOCAB_SIZE];
        memset(used, 0, sizeof(used));

        uint32_t base_cluster = (q % 8u) * 32u;
        for (uint32_t t = 0; t < n_terms; t++) {
            uint32_t tid;
            do {
                uint64_t r = glorp_splitmix64(&rng);
                if (t < 2) {
                    tid = (base_cluster + (uint32_t)(r % 32u)) % VOCAB_SIZE;
                } else {
                    tid = (uint32_t)(r % VOCAB_SIZE);
                }
            } while (used[tid]);
            used[tid] = 1;
            const char *w = vocab_word(tid);
            qterms[t] = lookup_term(idx, w, strlen(w));
            if (!qterms[t]) return 0;
        }

        QueryResult wand_res = query_wand(idx, qterms, n_terms);
        QueryResult daat_res = query_daat(idx, qterms, n_terms);

        if (wand_res.count != daat_res.count) return 0;
        for (uint32_t i = 0; i < wand_res.count; i++) {
            if (wand_res.results[i].doc_id != daat_res.results[i].doc_id) return 0;
            double diff = wand_res.results[i].score - daat_res.results[i].score;
            if (diff < 0) diff = -diff;
            if (diff > 1e-12) return 0;

            h = glorp_fnv1a64_u64(h, (uint64_t)wand_res.results[i].doc_id);
            h = glorp_fnv1a64_u64(h, f64_bits(wand_res.results[i].score));
        }

        total_wand_scored += wand_res.docs_scored;
        total_daat_scored += daat_res.docs_scored;
        h = glorp_fnv1a64_u64(h, (uint64_t)wand_res.docs_scored);
    }

    /* Sanity check: WAND pruned documents vs exhaustive DAAT */
    if (total_wand_scored >= total_daat_scored) return 0;
    h = glorp_fnv1a64_u64(h, (uint64_t)total_wand_scored);

    return h;
}
