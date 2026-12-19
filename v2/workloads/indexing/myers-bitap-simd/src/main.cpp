#include "myers.hpp"

static uint32_t xorshift32(uint32_t &s) {
    uint32_t x = s;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    s = x;
    return x;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    static const uint8_t DNA[4] = {'A', 'C', 'G', 'T'};
    constexpr uint32_t CORPUS_LEN = 8192u;
    uint8_t *corpus = (uint8_t *)glorp_malloc(CORPUS_LEN);

    uint32_t rng = 0x13572468u;
    for (uint32_t i = 0; i < CORPUS_LEN; i++) {
        corpus[i] = DNA[xorshift32(rng) & 3u];
    }

    MyersIndex *idx = (MyersIndex *)glorp_malloc(sizeof(MyersIndex));
    uint64_t h = glorp_fnv1a64_init();

    /* 1. Cross-check 128-bit Myers global edit distance against Wagner-Fischer DP across 64-bit boundaries */
    static const uint32_t test_lens[8] = {1u, 17u, 63u, 64u, 65u, 95u, 127u, 128u};
    uint8_t pat[128];
    uint8_t mutated[160];

    for (uint32_t t = 0; t < 8u; t++) {
        uint32_t m = test_lens[t];
        for (uint32_t i = 0; i < m; i++) {
            pat[i] = DNA[xorshift32(rng) & 3u];
        }
        myers_compile_pattern(*idx, pat, m);

        /* Construct mutated text with substitutions, insertions, and deletions */
        uint32_t n = 0;
        for (uint32_t i = 0; i < m; i++) {
            uint32_t op = xorshift32(rng) & 15u;
            if (op == 0u && n > 0u) {
                continue; /* deletion */
            } else if (op == 1u && n + 2u < 158u) {
                mutated[n++] = DNA[xorshift32(rng) & 3u]; /* insertion */
                mutated[n++] = pat[i];
            } else if (op == 2u) {
                mutated[n++] = DNA[(pat[i] + 1u) & 3u]; /* substitution */
            } else {
                mutated[n++] = pat[i];
            }
        }

        uint32_t d_myers = myers_global_distance_128(*idx, mutated, n);
        uint32_t d_wf = wagner_fischer_distance(pat, m, mutated, n);
        if (d_myers != d_wf) {
            return 0xDEAD0001ULL | t;
        }
        h = glorp_fnv1a64_u64(h, d_myers);
    }

    /* 2. Semi-global approximate search over 8 KB corpus with 24 patterns (lengths 65..128) */
    constexpr uint32_t MAX_MATCHES = 128u;
    MyersMatch *matches = (MyersMatch *)glorp_malloc(MAX_MATCHES * sizeof(MyersMatch));

    for (uint32_t q = 0; q < 24u; q++) {
        uint32_t m = 65u + (q * 11u) % 64u; /* strictly > 64 so both 64-bit SIMD lanes carry */
        uint32_t src_off = (q * 317u) % (CORPUS_LEN - m - 16u);

        /* Extract slice from corpus and inject 2..5 random edits */
        for (uint32_t i = 0; i < m; i++) {
            pat[i] = corpus[src_off + i];
        }
        uint32_t edits = 2u + (q % 4u);
        for (uint32_t e = 0; e < edits; e++) {
            uint32_t pos = (e * 19u + 5u) % m;
            uint8_t orig = pat[pos];
            uint8_t alt = DNA[(xorshift32(rng)) & 3u];
            if (alt == orig) {
                alt = (orig == 'A') ? 'C' : 'A';
            }
            pat[pos] = alt;
        }

        myers_compile_pattern(*idx, pat, m);
        uint32_t max_k = edits + 1u;
        uint32_t hits = myers_search_128(*idx, corpus, CORPUS_LEN, max_k, matches, MAX_MATCHES);
        if (hits == 0u) {
            return 0xDEAD0002ULL | q;
        }
        h = glorp_fnv1a64_u64(h, hits);
        for (uint32_t k = 0; k < hits; k++) {
            h = glorp_fnv1a64_u64(h, matches[k].end_pos);
            h = glorp_fnv1a64_u64(h, matches[k].distance);
        }
    }

    return h;
}
