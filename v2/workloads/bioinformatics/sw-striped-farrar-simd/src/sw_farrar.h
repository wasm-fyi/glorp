#ifndef SW_FARRAR_H
#define SW_FARRAR_H

#include <stdint.h>
#include <stddef.h>

#define SW_MAX_ALPHA 20

typedef struct {
    int32_t score;
    int32_t query_end;
    int32_t target_end;
    int32_t query_begin;
    int32_t target_begin;
    uint8_t used_i16_fallback;
} sw_result_t;

typedef struct {
    int32_t score;
    int32_t query_begin;
    int32_t query_end;
    int32_t target_begin;
    int32_t target_end;
    int32_t cigar_len;
    uint32_t cigar[1024]; /* (len << 4) | op, op: 0=M, 1=I, 2=D */
} sw_cigar_result_t;

typedef struct {
    int32_t alpha_size;
    int32_t gap_open_only; /* o: total gap of length L costs o + L * e */
    int32_t gap_ext;       /* e */
    int32_t bias;          /* max(0, -min_sub_score) */
    int8_t  mat[SW_MAX_ALPHA * SW_MAX_ALPHA];
} sw_scoring_t;

void sw_init_dna_scoring(sw_scoring_t *sc, int32_t match, int32_t mismatch, int32_t gap_open_only, int32_t gap_ext);
void sw_init_protein_scoring(sw_scoring_t *sc, int32_t gap_open_only, int32_t gap_ext);

/* Striped SIMD128 Farrar Smith-Waterman (16x u8 with automatic 8x i16 fallback on overflow). */
sw_result_t sw_farrar_align(
    const uint8_t *query, int32_t qlen,
    const uint8_t *target, int32_t tlen,
    const sw_scoring_t *sc
);

/* Direct 8x i16 striped SIMD128 entry point for testing/verification. */
sw_result_t sw_farrar_i16(
    const uint8_t *query, int32_t qlen,
    const uint8_t *target, int32_t tlen,
    const sw_scoring_t *sc
);

/* Exact scalar Gotoh local Smith-Waterman + CIGAR traceback. */
sw_cigar_result_t sw_scalar_align_cigar(
    const uint8_t *query, int32_t qlen,
    const uint8_t *target, int32_t tlen,
    const sw_scoring_t *sc,
    int with_cigar
);

#endif /* SW_FARRAR_H */
