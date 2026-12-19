#include "sais.h"
#include "glorp_shim.h"
#include "xxhash.h"

#define SMALL_CORPUS_LEN 4096
#define MAIN_CORPUS_LEN  98304

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    /* Phase 1: Self-verification on a 4,096-bp genomic locus */
    {
        uint8_t *t = (uint8_t *)glorp_malloc(SMALL_CORPUS_LEN);
        int32_t *sa = (int32_t *)glorp_malloc(SMALL_CORPUS_LEN * sizeof(int32_t));
        int32_t *lcp = (int32_t *)glorp_malloc(SMALL_CORPUS_LEN * sizeof(int32_t));
        uint8_t *bwt = (uint8_t *)glorp_malloc(SMALL_CORPUS_LEN);
        if (!t || !sa || !lcp || !bwt) return 0xDEAD0001ULL;

        generate_dna_corpus(t, SMALL_CORPUS_LEN, 0x123456789ABCDEF0ULL);
        if (sais_build_u8(t, sa, SMALL_CORPUS_LEN, 128) != 0) return 0xDEAD0002ULL;
        kasai_lcp_and_bwt(t, sa, lcp, bwt, SMALL_CORPUS_LEN);

        int vrc = verify_sa_lcp(t, sa, lcp, SMALL_CORPUS_LEN);
        if (vrc != 0) return 0xDEAD0010ULL ^ (uint64_t)(uint32_t)(-vrc);

        h ^= XXH64(sa, SMALL_CORPUS_LEN * sizeof(int32_t), 0xA11CEULL);
        h *= 1099511628211ULL;
        h ^= XXH64(lcp, SMALL_CORPUS_LEN * sizeof(int32_t), 0xB0B0ULL);
        h *= 1099511628211ULL;

        glorp_free(bwt);
        glorp_free(lcp);
        glorp_free(sa);
        glorp_free(t);
    }

    /* Phase 2: Full 96 KB multi-chromosome reference indexing + FM-index + Maximal Repeats */
    {
        uint8_t *t = (uint8_t *)glorp_malloc(MAIN_CORPUS_LEN);
        int32_t *sa = (int32_t *)glorp_malloc(MAIN_CORPUS_LEN * sizeof(int32_t));
        int32_t *lcp = (int32_t *)glorp_malloc(MAIN_CORPUS_LEN * sizeof(int32_t));
        uint8_t *bwt = (uint8_t *)glorp_malloc(MAIN_CORPUS_LEN);
        if (!t || !sa || !lcp || !bwt) return 0xDEAD0003ULL;

        generate_dna_corpus(t, MAIN_CORPUS_LEN, 0xCAFEBABE1337BEEFULL);
        if (sais_build_u8(t, sa, MAIN_CORPUS_LEN, 128) != 0) return 0xDEAD0004ULL;
        kasai_lcp_and_bwt(t, sa, lcp, bwt, MAIN_CORPUS_LEN);

        FmIndex fm;
        fm_index_build(&fm, bwt, MAIN_CORPUS_LEN);

        /* Backward-search 16 planted & background k-mer queries */
        for (int q = 0; q < 16; q++) {
            int32_t src_pos = 512 + q * 5500;
            int32_t klen = 14 + (q & 7);
            if (src_pos + klen >= MAIN_CORPUS_LEN - 2) continue;
            /* Ensure pattern does not span a chromosome separator */
            int valid = 1;
            for (int j = 0; j < klen; j++) {
                if (t[src_pos + j] < 'A') { valid = 0; break; }
            }
            if (!valid) continue;
            int32_t l = 0, r = 0;
            fm_index_search(&fm, t + src_pos, klen, &l, &r);
            if (r <= l) return 0xDEAD0020ULL ^ (uint64_t)(uint32_t)q;
            h = glorp_fnv1a64_u64(h, ((uint64_t)(uint32_t)l << 32) | (uint64_t)(uint32_t)r);
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)sa[l]);
        }

        RepeatStats stats;
        analyze_maximal_repeats(t, sa, lcp, bwt, MAIN_CORPUS_LEN, 32, &stats);

        h = glorp_fnv1a64_u64(h, stats.unique_substrings);
        h = glorp_fnv1a64_u64(h, stats.maximal_repeat_intervals);
        h = glorp_fnv1a64_u64(h, stats.supermaximal_repeats);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)stats.longest_repeat_len);
        h = glorp_fnv1a64_u64(h, stats.repeat_hash);

        h ^= XXH64(sa, MAIN_CORPUS_LEN * sizeof(int32_t), 0x5A15ULL);
        h *= 1099511628211ULL;
        h ^= XXH64(lcp, MAIN_CORPUS_LEN * sizeof(int32_t), 0x1C9ULL);
        h *= 1099511628211ULL;
        h ^= XXH64(bwt, MAIN_CORPUS_LEN, 0xB77ULL);
        h *= 1099511628211ULL;

        glorp_free(fm.occ);
        glorp_free(bwt);
        glorp_free(lcp);
        glorp_free(sa);
        glorp_free(t);
    }

    return h;
}
