#include "tcr.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <string.h>

static const char *V_TEMPLATES[8] = {
    "GAGATCCGGTCCACAAAGCTGGAGGACTCAGCCATGTACTTCTGTGCCAGC",
    "CTGAGCTCTGCCTTGGAGCTGGAGGACTCAGCCCTGTATCTCTGTGCCAGC",
    "GTGAGCACCTTGGAGCTGGGGGACTCGGCCCTTTATCTTTACTGTGCCAGC",
    "CTGACATCCAGTGTGCCGGCTGAGGACTCGGCCGTGTATTTCTGTGCCAGT",
    "CTGACCCTGGAGTCTGCCAGGCCCTCACATACCTCTCAGTACTGTGCCAGA",
    "CTGAGATCCAGTCTGCAGCCAGAAGACTCGGCCGTGTATTTCTGCGCCAGC",
    "CTGACCGTGACATCGGCCCAAAAGAACCCGACAGCTTTCTATCTGTGCCAGT",
    "CTGGCCCTGAGGGTGGACACGATGAAGACCCAGTGGCCCTACTGCAGTGCT"
};

static const char *D_CORES[4] = {
    "ACAGGGGGC",
    "ACTAGCGGGGGG",
    "ACTAGCGGGAGG",
    "ACAGGGGGT"
};

static const char *J_TEMPLATES[8] = {
    "TTTGGACAAGGAACCAGACTGACAGTTGTAG",
    "TTCGGTTCGGGGACCAGGTTAACCGTTGTAG",
    "TTTGGAGATGGGACTCGACTCTCCATCCTAG",
    "TTCGGGCCAGGCACGCGGCTCCTGGTGCTAG",
    "TTTGGCCCAGGCACCCGGCTGACAGTGCTAG",
    "TTCGGGCCAGGAACCCGGCTCACCGTGCTAG",
    "TTCGGACCGGGCAACCGGCTCACCGTCCTAG",
    "TTCGGCTCGGGGACCAGACTGACCGTCCTGG"
};

static const char BASES[4] = { 'A', 'C', 'G', 'T' };

static size_t synth_rearranged_read(uint32_t idx, char *buf, size_t cap) {
    uint64_t rng = 0x544352564a44ULL ^ (uint64_t)idx * 0x9e3779b97f4a7c15ULL;
    uint32_t v = (uint32_t)(glorp_splitmix64(&rng) & 7u);
    uint32_t d = (uint32_t)(glorp_splitmix64(&rng) & 3u);
    uint32_t j = (uint32_t)(glorp_splitmix64(&rng) & 7u);

    char raw[192];
    size_t pos = 0;

    const char *vt = V_TEMPLATES[v];
    size_t vl = strlen(vt);
    memcpy(raw + pos, vt, vl);
    pos += vl;

    /* 5' N1 additions (divisible by 3 for productive reads; +1/+2 on frameshift cases) */
    uint32_t n1_codons = 1u + (uint32_t)(glorp_splitmix64(&rng) % 3u);
    for (uint32_t k = 0; k < n1_codons * 3u; k++) {
        raw[pos++] = BASES[glorp_splitmix64(&rng) & 3u];
    }

    /* Optional deliberate frameshift or stop codon every 9th / 13th read */
    if ((idx % 9u) == 4u) {
        raw[pos++] = 'C'; /* +1 frameshift */
    } else if ((idx % 13u) == 7u) {
        /* Insert in-frame stop TAG */
        raw[pos++] = 'T';
        raw[pos++] = 'A';
        raw[pos++] = 'G';
    }

    /* D-gene core trimmed at ends */
    const char *dc = D_CORES[d];
    size_t dl = strlen(dc);
    memcpy(raw + pos, dc, dl);
    pos += dl;

    /* Pad to codon boundary + N2 additions */
    uint32_t rem = (uint32_t)(pos % 3u);
    if ((idx % 9u) != 4u && rem != 0u) {
        for (uint32_t p = rem; p < 3u; p++) {
            raw[pos++] = BASES[glorp_splitmix64(&rng) & 3u];
        }
    }
    uint32_t n2_codons = 1u + (uint32_t)(glorp_splitmix64(&rng) & 1u);
    for (uint32_t k = 0; k < n2_codons * 3u; k++) {
        raw[pos++] = BASES[glorp_splitmix64(&rng) & 3u];
    }

    const char *jt = J_TEMPLATES[j];
    size_t jl = strlen(jt);
    if (pos + jl < cap) {
        memcpy(raw + pos, jt, jl);
        pos += jl;
    }
    raw[pos] = '\0';

    /* Every 5th read is antisense (reverse-complemented) */
    if ((idx % 5u) == 2u) {
        tcr_reverse_complement(raw, buf, pos);
    } else {
        memcpy(buf, raw, pos + 1);
    }
    return pos;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = glorp_fnv1a64_init();
    uint32_t productive_cnt = 0;
    uint32_t frameshift_cnt = 0;
    uint32_t stop_cnt = 0;
    uint32_t revcomp_cnt = 0;

    char read_buf[224];
    for (uint32_t i = 0; i < 192u; i++) {
        size_t rlen = synth_rearranged_read(i, read_buf, sizeof(read_buf));
        TcrAnnotation ann;
        tcr_annotate_read(read_buf, rlen, &ann);

        if (ann.flags & TCR_FLAG_PRODUCTIVE) productive_cnt++;
        if (ann.flags & TCR_FLAG_FRAMESHIFT) frameshift_cnt++;
        if (ann.flags & TCR_FLAG_STOP_CODON) stop_cnt++;
        if (ann.flags & TCR_FLAG_REV_COMP) revcomp_cnt++;

        uint64_t h = XXH64(ann.cdr3_aa, ann.cdr3_aa_len, (uint64_t)ann.v_id * 131u + ann.j_id);
        acc = glorp_fnv1a64_u64(acc, h);
        acc = glorp_fnv1a64_u64(acc, ((uint64_t)ann.flags << 32) | ((uint64_t)ann.d_id << 24) |
                                     ((uint64_t)ann.d_score << 16) | ann.cdr3_nt_len);
    }

    acc = glorp_fnv1a64_u64(acc, ((uint64_t)productive_cnt << 48) | ((uint64_t)frameshift_cnt << 32) |
                                 ((uint64_t)stop_cnt << 16) | revcomp_cnt);
    return acc;
}
