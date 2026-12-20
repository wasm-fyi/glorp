#include "index.h"
#include "xxhash.h"
#include <math.h>

static uint32_t xorshift32(uint32_t *s) {
    uint32_t x = *s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    *s = x;
    return x;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    InvertedIndex *idx = build_synthetic_index(0x20261218u);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, idx->num_docs);
    h = glorp_fnv1a64_u64(h, idx->num_terms);

    /* Verify xxHash term dictionary lookup */
    uint64_t t42_hash = XXH64("term_042", 8, 0x9E3779B97F4A7C15ULL);
    if (lookup_term_by_hash(idx, t42_hash) != 42u) {
        return 0xDEAD0001ULL;
    }

    uint32_t rng = 0x7F4A7C15u;
    uint32_t total_skipped = 0;
    uint32_t total_pruned = 0;

    /* Run 48 multi-term disjunctive queries (5..10 terms mixing high-df and rare high-IDF terms) */
    for (uint32_t q = 0; q < 48u; q++) {
        uint32_t n_terms = 5u + (q % 6u);
        uint32_t terms[MAX_QUERY_LEN];
        for (uint32_t i = 0; i < n_terms; i++) {
            /* Mix low-index head terms (0..25) and tail terms (40..250) */
            uint32_t tid;
            if ((i & 1u) == 0u) {
                tid = xorshift32(&rng) % 24u;
            } else {
                tid = 30u + (xorshift32(&rng) % (NUM_TERMS - 30u));
            }
            /* Ensure unique term IDs in query */
            int dup = 1;
            while (dup) {
                dup = 0;
                for (uint32_t k = 0; k < i; k++) {
                    if (terms[k] == tid) {
                        tid = (tid + 1u) % NUM_TERMS;
                        dup = 1;
                        break;
                    }
                }
            }
            terms[i] = tid;
        }

        SearchResult ms = search_maxscore(idx, terms, n_terms);
        total_skipped += ms.blocks_skipped;
        total_pruned += ms.non_essential_pruned;

        /* Cross-check first 12 queries against exhaustive scorer for exact top-K equivalence */
        if (q < 12u) {
            SearchResult ex = search_exhaustive(idx, terms, n_terms);
            if (ms.count != ex.count) return 0xDEAD0002ULL | q;
            for (uint32_t k = 0; k < ms.count; k++) {
                float diff = fabsf(ms.hits[k].score - ex.hits[k].score);
                if (diff > 1e-5f) return 0xDEAD0003ULL | q;
                /* Only enforce doc_id match when score isn't an exact float tie */
                if (k + 1u < ms.count && fabsf(ms.hits[k].score - ms.hits[k + 1u].score) > 1e-6f) {
                    if (ms.hits[k].doc_id != ex.hits[k].doc_id) return 0xDEAD0004ULL | q;
                }
            }
        }

        h = glorp_fnv1a64_u64(h, ms.count);
        for (uint32_t k = 0; k < ms.count; k++) {
            uint32_t score_bits = 0;
            __builtin_memcpy(&score_bits, &ms.hits[k].score, 4);
            h = glorp_fnv1a64_u64(h, ms.hits[k].doc_id);
            h = glorp_fnv1a64_u64(h, score_bits);
        }
    }

    if (total_skipped == 0 || total_pruned == 0) {
        return 0xDEAD0005ULL;
    }
    h = glorp_fnv1a64_u64(h, total_skipped);
    h = glorp_fnv1a64_u64(h, total_pruned);
    return h;
}
