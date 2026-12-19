#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "glorp_shim.h"
#include "xxhash.h"
#include "wfa.h"

#define WFA_ARENA_BYTES (2u * 1024u * 1024u)
#define MAX_SEQ_LEN 1200
#define MAX_CIGAR_LEN 2400

static int validate_cigar(
    const uint8_t *pattern, int32_t plen,
    const uint8_t *text, int32_t tlen,
    const wfa_penalties_t *pen,
    const wfa_result_t *res
) {
    if (res->score < 0) return 0;
    int32_t pi = 0;
    int32_t ti = 0;
    int32_t cost = 0;

    for (int32_t idx = 0; idx < res->cigar_len; idx++) {
        uint32_t len = res->cigar[idx] >> 4;
        uint32_t op = res->cigar[idx] & 0xFu;
        if (len == 0) return 0;

        if (op == 0) { /* '=' */
            for (uint32_t k = 0; k < len; k++) {
                if (pi >= plen || ti >= tlen) return 0;
                if (pattern[pi] != text[ti]) return 0;
                pi++; ti++;
            }
        } else if (op == 1) { /* 'X' */
            for (uint32_t k = 0; k < len; k++) {
                if (pi >= plen || ti >= tlen) return 0;
                if (pattern[pi] == text[ti]) return 0;
                pi++; ti++;
            }
            cost += (int32_t)len * pen->mismatch;
        } else if (op == 2) { /* 'I' (consumes text) */
            ti += (int32_t)len;
            if (ti > tlen) return 0;
            cost += pen->gap_open + (int32_t)len * pen->gap_ext;
        } else if (op == 3) { /* 'D' (consumes pattern) */
            pi += (int32_t)len;
            if (pi > plen) return 0;
            cost += pen->gap_open + (int32_t)len * pen->gap_ext;
        } else {
            return 0;
        }
    }

    if (pi != plen || ti != tlen) return 0;
    if (cost != res->score) return 0;
    return 1;
}

static void synth_dna_read(uint64_t *rng, uint8_t *buf, int32_t len) {
    static const char BASES[4] = {'A', 'C', 'G', 'T'};
    for (int32_t i = 0; i < len; i++) {
        buf[i] = (uint8_t)BASES[glorp_splitmix64(rng) & 3u];
    }
}

static int32_t mutate_read(
    uint64_t *rng,
    const uint8_t *src, int32_t slen,
    uint8_t *dst, int32_t dcap,
    int32_t snp_pm, int32_t indel_pm
) {
    static const char BASES[4] = {'A', 'C', 'G', 'T'};
    int32_t si = 0;
    int32_t di = 0;
    while (si < slen && di < dcap) {
        uint64_t r = glorp_splitmix64(rng) % 1000u;
        if (r < (uint64_t)indel_pm) {
            int32_t g = 1 + (int32_t)(glorp_splitmix64(rng) % 3u);
            if ((glorp_splitmix64(rng) & 1u) == 0u) {
                si += g;
                if (si > slen) si = slen;
            } else {
                for (int32_t k = 0; k < g && di < dcap; k++) {
                    dst[di++] = (uint8_t)BASES[glorp_splitmix64(rng) & 3u];
                }
            }
        } else if (r < (uint64_t)(indel_pm + snp_pm)) {
            uint8_t orig = src[si++];
            uint8_t alt = orig;
            while (alt == orig) {
                alt = (uint8_t)BASES[glorp_splitmix64(rng) & 3u];
            }
            dst[di++] = alt;
        } else {
            dst[di++] = src[si++];
        }
    }
    return di;
}

static int run_kat(uint8_t *arena, uint32_t *cigar) {
    wfa_penalties_t pen = {4, 6, 2};
    const char *p0 = "ACGTACGTACGTACGTACGTACGTACGTACGT";
    wfa_result_t r0 = wfa_align((const uint8_t *)p0, 32, (const uint8_t *)p0, 32, &pen, arena, WFA_ARENA_BYTES, cigar, MAX_CIGAR_LEN);
    if (r0.score != 0 || !validate_cigar((const uint8_t *)p0, 32, (const uint8_t *)p0, 32, &pen, &r0)) return -1;

    uint64_t rng = 0xCAFEBABE12345678ULL;
    uint8_t pat[160], txt[190];
    for (int k = 0; k < 6; k++) {
        int32_t plen = 90 + k * 10;
        synth_dna_read(&rng, pat, plen);
        int32_t tlen = mutate_read(&rng, pat, plen, txt, 190, 40 + k * 10, 15 + k * 5);

        wfa_result_t rw = wfa_align(pat, plen, txt, tlen, &pen, arena, WFA_ARENA_BYTES, cigar, MAX_CIGAR_LEN);
        int32_t ref_score = wfa_scalar_gotoh_global(pat, plen, txt, tlen, &pen);
        if (rw.score != ref_score) return -2;
        if (!validate_cigar(pat, plen, txt, tlen, &pen, &rw)) return -3;
    }

    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint8_t *arena = (uint8_t *)glorp_malloc(WFA_ARENA_BYTES);
    uint32_t *cigar = (uint32_t *)glorp_malloc(MAX_CIGAR_LEN * sizeof(uint32_t));

    int kat = run_kat(arena, cigar);
    if (kat != 1) {
        return 0xDEAD0010ULL + (uint64_t)(-kat);
    }

    uint64_t rng = 0x9E3779B97F4A7C15ULL;
    uint64_t acc = glorp_fnv1a64_init();

    uint8_t *pat = (uint8_t *)glorp_malloc(MAX_SEQ_LEN + 32);
    uint8_t *txt = (uint8_t *)glorp_malloc(MAX_SEQ_LEN + 64);

    static const wfa_penalties_t pen_modes[2] = {
        {4, 6, 2}, /* minimap2-like short/ONT affine */
        {2, 4, 1}  /* permissive divergent reads */
    };

    /* Align 28 read pairs spanning 160..960 bp and 2%..10% divergence */
    for (int i = 0; i < 28; i++) {
        int32_t plen = 160 + (i % 7) * 128;
        int32_t snp_pm = 15 + (i % 5) * 14;
        int32_t indel_pm = 6 + (i % 4) * 5;
        const wfa_penalties_t *pen = &pen_modes[i & 1];

        synth_dna_read(&rng, pat, plen);
        int32_t tlen = mutate_read(&rng, pat, plen, txt, MAX_SEQ_LEN + 32, snp_pm, indel_pm);

        wfa_result_t r = wfa_align(pat, plen, txt, tlen, pen, arena, WFA_ARENA_BYTES, cigar, MAX_CIGAR_LEN);
        if (!validate_cigar(pat, plen, txt, tlen, pen, &r)) {
            return 0xDEAD0002ULL;
        }

        uint64_t ch = XXH64(r.cigar, (size_t)r.cigar_len * sizeof(uint32_t), 0xBF58476D1CE4E5B9ULL);
        acc = glorp_fnv1a64_u64(acc, ch ^ ((uint64_t)(uint32_t)r.score << 32) ^ (uint64_t)(uint32_t)r.num_wavefronts);
    }

    return acc;
}
