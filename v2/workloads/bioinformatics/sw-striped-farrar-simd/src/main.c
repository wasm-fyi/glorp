#include <stdint.h>
#include <stddef.h>
#include <string.h>

#include "glorp_shim.h"
#include "xxhash.h"
#include "sw_farrar.h"

void sw_synth_seq(uint64_t *rng, uint8_t *dst, int32_t len, int32_t alpha);
void sw_plant_homolog(
    uint64_t *rng,
    const uint8_t *query, int32_t q_off, int32_t q_span,
    uint8_t *target, int32_t t_off, int32_t t_cap,
    int32_t alpha
);

static int verify_kat_and_parity(void) {
    sw_scoring_t dna_sc;
    sw_init_dna_scoring(&dna_sc, 2, 4, 4, 2);

    /* Identical 48-bp DNA sequence -> score = 96 */
    uint8_t q1[64], t1[96];
    uint64_t rng = 0x1122334455667788ULL;
    sw_synth_seq(&rng, q1, 48, 4);
    sw_synth_seq(&rng, t1, 96, 4);
    memcpy(t1 + 20, q1, 48);

    sw_result_t r_simd = sw_farrar_align(q1, 48, t1, 96, &dna_sc);
    sw_cigar_result_t r_scal = sw_scalar_align_cigar(q1, 48, t1, 96, &dna_sc, 1);
    if (r_simd.score != r_scal.score || r_simd.score != 96) return -1;
    if (r_simd.query_end != r_scal.query_end || r_simd.target_end != r_scal.target_end) return -2;

    /* Long 180-bp near-identical match triggering u8->i16 overflow fallback (score > 255) */
    uint8_t q2[180], t2[240];
    sw_synth_seq(&rng, q2, 180, 4);
    sw_synth_seq(&rng, t2, 240, 4);
    memcpy(t2 + 30, q2, 170);
    t2[30 + 60] ^= 1; /* 1 SNP */

    sw_result_t r2_simd = sw_farrar_align(q2, 180, t2, 240, &dna_sc);
    sw_result_t r2_i16  = sw_farrar_i16(q2, 180, t2, 240, &dna_sc);
    sw_cigar_result_t r2_scal = sw_scalar_align_cigar(q2, 180, t2, 240, &dna_sc, 1);
    if (!r2_simd.used_i16_fallback) return -3;
    if (r2_simd.score != r2_scal.score || r2_i16.score != r2_scal.score) return -4;

    /* Protein scoring test with multi-segment lazy-F chains */
    sw_scoring_t prot_sc;
    sw_init_protein_scoring(&prot_sc, 10, 1);
    uint8_t pq[96], pt[140];
    sw_synth_seq(&rng, pq, 96, 20);
    sw_synth_seq(&rng, pt, 140, 20);
    sw_plant_homolog(&rng, pq, 8, 72, pt, 24, 140, 20);
    sw_result_t rp_simd = sw_farrar_align(pq, 96, pt, 140, &prot_sc);
    sw_cigar_result_t rp_scal = sw_scalar_align_cigar(pq, 96, pt, 140, &prot_sc, 1);
    if (rp_simd.score != rp_scal.score) return -5;

    return 1;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    int kat = verify_kat_and_parity();
    if (kat != 1) {
        return 0xDEAD0010ULL + (uint64_t)(-kat);
    }

    uint64_t rng = 0xD1B54A32D192ED03ULL;
    uint64_t acc = glorp_fnv1a64_init();

    sw_scoring_t dna_sc;
    sw_init_dna_scoring(&dna_sc, 2, 4, 4, 2);

    sw_scoring_t prot_sc;
    sw_init_protein_scoring(&prot_sc, 10, 1);

    /* Phase 1: DNA database search (12 queries x 24 targets, lengths 96..420) */
    enum { N_DNA_Q = 12, N_DNA_T = 24, MAX_LEN = 440 };
    uint8_t *dna_queries = (uint8_t *)glorp_malloc(N_DNA_Q * MAX_LEN);
    int32_t dna_qlens[N_DNA_Q];
    uint8_t *dna_targets = (uint8_t *)glorp_malloc(N_DNA_T * MAX_LEN);
    int32_t dna_tlens[N_DNA_T];

    for (int q = 0; q < N_DNA_Q; q++) {
        dna_qlens[q] = 88 + (q * 19);
        sw_synth_seq(&rng, dna_queries + q * MAX_LEN, dna_qlens[q], 5);
    }
    for (int t = 0; t < N_DNA_T; t++) {
        dna_tlens[t] = 240 + (t * 8);
        uint8_t *tptr = dna_targets + t * MAX_LEN;
        sw_synth_seq(&rng, tptr, dna_tlens[t], 5);
        if ((t & 1) == 0) {
            int qidx = (t / 2) % N_DNA_Q;
            int32_t span = dna_qlens[qidx] - 16;
            sw_plant_homolog(&rng, dna_queries + qidx * MAX_LEN, 8, span, tptr, 32, dna_tlens[t], 5);
        }
    }

    for (int q = 0; q < N_DNA_Q; q++) {
        const uint8_t *qptr = dna_queries + q * MAX_LEN;
        int32_t qlen = dna_qlens[q];
        int32_t best_t = -1;
        int32_t best_score = -1;

        for (int t = 0; t < N_DNA_T; t++) {
            const uint8_t *tptr = dna_targets + t * MAX_LEN;
            sw_result_t r = sw_farrar_align(qptr, qlen, tptr, dna_tlens[t], &dna_sc);
            acc = glorp_fnv1a64_u64(acc, ((uint64_t)(uint32_t)r.score << 32) ^
                                         ((uint64_t)(uint32_t)r.query_end << 16) ^
                                         (uint64_t)(uint32_t)r.target_end ^
                                         (uint64_t)r.used_i16_fallback);
            if (r.score > best_score) {
                best_score = r.score;
                best_t = t;
            }
        }

        if (best_t >= 0) {
            sw_cigar_result_t cig = sw_scalar_align_cigar(
                qptr, qlen, dna_targets + best_t * MAX_LEN, dna_tlens[best_t], &dna_sc, 1
            );
            if (cig.score != best_score) {
                return 0xDEAD0002ULL;
            }
            uint64_t ch = XXH64(cig.cigar, (size_t)cig.cigar_len * sizeof(uint32_t), 0x9E3779B97F4A7C15ULL);
            acc = glorp_fnv1a64_u64(acc, ch ^ ((uint64_t)(uint32_t)cig.query_begin << 16) ^ (uint64_t)(uint32_t)cig.target_begin);
        }
    }

    /* Phase 2: Protein database search (10 queries x 20 targets) */
    enum { N_PROT_Q = 10, N_PROT_T = 20 };
    uint8_t *prot_queries = (uint8_t *)glorp_malloc(N_PROT_Q * MAX_LEN);
    int32_t prot_qlens[N_PROT_Q];
    uint8_t *prot_targets = (uint8_t *)glorp_malloc(N_PROT_T * MAX_LEN);
    int32_t prot_tlens[N_PROT_T];

    for (int q = 0; q < N_PROT_Q; q++) {
        prot_qlens[q] = 72 + (q * 16);
        sw_synth_seq(&rng, prot_queries + q * MAX_LEN, prot_qlens[q], 20);
    }
    for (int t = 0; t < N_PROT_T; t++) {
        prot_tlens[t] = 200 + (t * 10);
        uint8_t *tptr = prot_targets + t * MAX_LEN;
        sw_synth_seq(&rng, tptr, prot_tlens[t], 20);
        if ((t & 1) == 0) {
            int qidx = (t / 2) % N_PROT_Q;
            int32_t span = prot_qlens[qidx] - 12;
            sw_plant_homolog(&rng, prot_queries + qidx * MAX_LEN, 6, span, tptr, 20, prot_tlens[t], 20);
        }
    }

    for (int q = 0; q < N_PROT_Q; q++) {
        const uint8_t *qptr = prot_queries + q * MAX_LEN;
        int32_t qlen = prot_qlens[q];
        int32_t best_t = -1;
        int32_t best_score = -1;

        for (int t = 0; t < N_PROT_T; t++) {
            const uint8_t *tptr = prot_targets + t * MAX_LEN;
            sw_result_t r = sw_farrar_align(qptr, qlen, tptr, prot_tlens[t], &prot_sc);
            acc = glorp_fnv1a64_u64(acc, ((uint64_t)(uint32_t)r.score << 32) ^
                                         ((uint64_t)(uint32_t)r.query_end << 16) ^
                                         (uint64_t)(uint32_t)r.target_end);
            if (r.score > best_score) {
                best_score = r.score;
                best_t = t;
            }
        }

        if (best_t >= 0) {
            sw_cigar_result_t cig = sw_scalar_align_cigar(
                qptr, qlen, prot_targets + best_t * MAX_LEN, prot_tlens[best_t], &prot_sc, 1
            );
            if (cig.score != best_score) {
                return 0xDEAD0003ULL;
            }
            uint64_t ch = XXH64(cig.cigar, (size_t)cig.cigar_len * sizeof(uint32_t), 0xBF58476D1CE4E5B9ULL);
            acc = glorp_fnv1a64_u64(acc, ch ^ (uint64_t)(uint32_t)cig.cigar_len);
        }
    }

    return acc;
}
