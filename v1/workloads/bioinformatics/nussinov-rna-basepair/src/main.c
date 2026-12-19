#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"
#include "nussinov.h"
#include "xxhash.h"

static bool str_eq(const char *a, const char *b, int32_t n) {
    for (int32_t i = 0; i < n; i++) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

static int32_t cstr_len(const char *s) {
    int32_t n = 0;
    while (s[n] != '\0') n++;
    return n;
}

static bool verify_rna_invariants(void) {
    char db[64];

    /* 1. Classic hairpin "GGGAAACCC" with min_loop=3 -> 3 pairs "(((...)))" */
    NussinovResult r1 = nussinov_fold("GGGAAACCC", 9, 3, db);
    if (!r1.valid || r1.max_pairs != 3 || !str_eq(db, "(((...)))", 9)) return false;

    /* 2. Minimum loop enforcement: "GCGC" (len 4) with min_loop=3 cannot pair -> 0 pairs */
    NussinovResult r2 = nussinov_fold("GCGC", 4, 3, db);
    if (!r2.valid || r2.max_pairs != 0 || !str_eq(db, "....", 4)) return false;

    /* 3. Wobble G-U pairing allowed: "GGGUUUACCC" */
    NussinovResult r3 = nussinov_fold("GGGUUUACCC", 10, 3, db);
    if (!r3.valid || r3.max_pairs < 3) return false;

    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_rna_invariants()) {
        return 0xDEAD0001ULL;
    }

    /* Realistic structured RNAs (yeast tRNA-Phe & 5S rRNA domain motifs) */
    const char *motifs[3] = {
        "GCGGAUUUAGCUCAGUUGGGAGAGCGCCAGACUGAAGAUCUGGAGGUCCUGUGUUCGAUCCACAGAAUUCGCACCA",
        "GCCUGGCGGCCGUAGCGCGGUGGUCCCACCUGACCCCAUGCCGAACUCAGAAGUGAAACGCCGUAGCGCCGAUGGUAGUGUGGGGUCUCCCCAUGCGAGAGUAGGGAACUGCCAGGCAU",
        "GGGCUGCGGUGAUCUGGAAGUUAAGCUCUGGUAGCGUCAGCCGUCCACCAGACUGUUACCUCUGCGGUGGCAACGGUCCUUGAAAGGGCU"
    };

    XXH64_state_t *hasher = XXH64_createState();
    XXH64_reset(hasher, 0x9E3779B97F4A7C15ULL);

    char *dot_buf = (char *)glorp_malloc(256);
    char *seq_buf = (char *)glorp_malloc(256);
    if (!dot_buf || !seq_buf) return 0xDEAD0002ULL;

    for (int32_t m = 0; m < 3; m++) {
        int32_t len = cstr_len(motifs[m]);
        NussinovResult r = nussinov_fold(motifs[m], len, 3, dot_buf);
        if (!r.valid) return 0xDEAD0003ULL;

        XXH64_update(hasher, &r.max_pairs, sizeof(r.max_pairs));
        XXH64_update(hasher, &r.hairpin_count, sizeof(r.hairpin_count));
        XXH64_update(hasher, dot_buf, (size_t)len);
    }

    /* Fold 6 deterministic synthetic RNAs of lengths 72..132 nt */
    const char bases[4] = {'A', 'C', 'G', 'U'};
    uint64_t rng = 0x524E415F20261218ULL;
    const int32_t lengths[6] = {72, 84, 96, 108, 120, 132};

    for (int32_t s = 0; s < 6; s++) {
        int32_t n = lengths[s];
        for (int32_t i = 0; i < n; i++) {
            uint64_t rv = glorp_splitmix64(&rng);
            /* Slight GC bias (56%) typical of structured ncRNAs */
            uint32_t bucket = (uint32_t)(rv % 100ULL);
            if (bucket < 22) seq_buf[i] = 'A';
            else if (bucket < 50) seq_buf[i] = 'C';
            else if (bucket < 78) seq_buf[i] = 'G';
            else seq_buf[i] = bases[rv & 3ULL];
        }
        seq_buf[n] = '\0';

        NussinovResult r = nussinov_fold(seq_buf, n, 3, dot_buf);
        if (!r.valid) return 0xDEAD0004ULL;

        XXH64_update(hasher, &r.max_pairs, sizeof(r.max_pairs));
        XXH64_update(hasher, &r.hairpin_count, sizeof(r.hairpin_count));
        XXH64_update(hasher, dot_buf, (size_t)n);
    }

    uint64_t digest = XXH64_digest(hasher);
    XXH64_freeState(hasher);
    return digest;
}
