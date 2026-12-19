#ifndef SAIS_H
#define SAIS_H

#include <stddef.h>
#include <stdint.h>

/* Build suffix array SA[0..n-1] for byte string T[0..n-1] where T[n-1]==0 is unique sentinel. */
int sais_build_u8(const uint8_t *T, int32_t *SA, int32_t n, int32_t k);

/* Build Kasai LCP[0..n-1] and BWT[0..n-1] from T[0..n-1] and SA[0..n-1]. */
void kasai_lcp_and_bwt(const uint8_t *T, const int32_t *SA, int32_t *LCP, uint8_t *BWT, int32_t n);

/* Verify SA ordering and exact LCP values on a test slice. Returns 0 on success, <0 on error. */
int verify_sa_lcp(const uint8_t *T, const int32_t *SA, const int32_t *LCP, int32_t n);

/* FM-index checkpointed rank table over BWT for exact backward-search verification. */
typedef struct {
    int32_t n;
    int32_t C[256];
    int32_t n_blocks;
    int32_t *occ; /* n_blocks * 5 for symbols {$, A, C, G, T} */
    const uint8_t *bwt;
} FmIndex;

void fm_index_build(FmIndex *fm, const uint8_t *bwt, int32_t n);
void fm_index_search(const FmIndex *fm, const uint8_t *pat, int32_t len, int32_t *out_l, int32_t *out_r);

/* Maximal-repeat & unique substring analytics using monotone LCP stack + BWT left-diversity. */
typedef struct {
    uint64_t unique_substrings;
    uint32_t maximal_repeat_intervals;
    uint32_t supermaximal_repeats;
    int32_t longest_repeat_len;
    int32_t longest_repeat_pos1;
    int32_t longest_repeat_pos2;
    uint32_t length_hist[8];
    uint64_t repeat_hash;
} RepeatStats;

void analyze_maximal_repeats(
    const uint8_t *T,
    const int32_t *SA,
    const int32_t *LCP,
    const uint8_t *BWT,
    int32_t n,
    int32_t min_len,
    RepeatStats *out
);

/* Synthesize deterministic multi-chromosome DNA reference corpus of length total_len (with trailing 0). */
void generate_dna_corpus(uint8_t *buf, int32_t total_len, uint64_t seed);

#endif /* SAIS_H */
