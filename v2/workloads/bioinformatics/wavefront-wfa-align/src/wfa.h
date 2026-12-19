#ifndef WFA_H
#define WFA_H

#include <stdint.h>
#include <stddef.h>

#define WFA_NULL (-10000000)

typedef struct {
    int32_t mismatch;  /* x > 0 */
    int32_t gap_open;  /* o >= 0 */
    int32_t gap_ext;   /* e > 0; gap of length L costs o + L * e */
} wfa_penalties_t;

typedef struct {
    int32_t lo;
    int32_t hi;
    int32_t *offsets; /* indexed by offsets[k - lo] */
} wfa_wavefront_t;

typedef struct {
    int32_t score;
    int32_t cigar_len;
    uint32_t *cigar; /* (run_len << 4) | op; op: 0='=', 1='X', 2='I', 3='D' */
    int32_t num_wavefronts;
} wfa_result_t;

/* SIMD128 LCP extension along diagonal (implemented in wfa_extend_simd.c). */
int32_t wfa_lcp_simd(const uint8_t *a, const uint8_t *b, int32_t max_len);

/* Run exact gap-affine Wavefront Alignment and recover full CIGAR. */
wfa_result_t wfa_align(
    const uint8_t *pattern, int32_t plen,
    const uint8_t *text, int32_t tlen,
    const wfa_penalties_t *pen,
    uint8_t *arena_buf, size_t arena_cap,
    uint32_t *cigar_out, int32_t cigar_cap
);

/* Exact scalar Gotoh global edit-penalty reference for KAT & parity checks. */
int32_t wfa_scalar_gotoh_global(
    const uint8_t *pattern, int32_t plen,
    const uint8_t *text, int32_t tlen,
    const wfa_penalties_t *pen
);

#endif /* WFA_H */
