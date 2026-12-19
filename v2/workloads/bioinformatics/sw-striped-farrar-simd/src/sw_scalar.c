#include "sw_farrar.h"
#include "glorp_shim.h"
#include <string.h>

void sw_init_dna_scoring(sw_scoring_t *sc, int32_t match, int32_t mismatch, int32_t gap_open_only, int32_t gap_ext) {
    sc->alpha_size = 5;
    sc->gap_open_only = gap_open_only;
    sc->gap_ext = gap_ext;
    int32_t min_val = 0;
    for (int i = 0; i < 5; i++) {
        for (int j = 0; j < 5; j++) {
            int32_t v;
            if (i == 4 || j == 4) {
                v = -1; /* ambiguous N */
            } else {
                v = (i == j) ? match : -mismatch;
            }
            sc->mat[i * 5 + j] = (int8_t)v;
            if (v < min_val) min_val = v;
        }
    }
    sc->bias = (min_val < 0) ? -min_val : 0;
}

void sw_init_protein_scoring(sw_scoring_t *sc, int32_t gap_open_only, int32_t gap_ext) {
    /* Deterministic BLOSUM62-style 20x20 amino acid similarity matrix */
    static const int8_t diag[20] = {
        4, 5, 6, 6, 9, 5, 5, 6, 8, 4, 4, 5, 5, 6, 7, 4, 5, 11, 7, 4
    };
    sc->alpha_size = 20;
    sc->gap_open_only = gap_open_only;
    sc->gap_ext = gap_ext;
    int32_t min_val = 0;
    for (int i = 0; i < 20; i++) {
        for (int j = 0; j < 20; j++) {
            int32_t v;
            if (i == j) {
                v = diag[i];
            } else {
                /* Group physicochemical similarity classes */
                int cls_i = i / 4;
                int cls_j = j / 4;
                uint32_t mix = (uint32_t)((i * 31 + j * 17) ^ (i * j));
                if (cls_i == cls_j) {
                    v = (int32_t)(mix % 4u) - 1; /* -1 .. +2 */
                } else {
                    v = -1 - (int32_t)(mix % 4u); /* -1 .. -4 */
                }
            }
            sc->mat[i * 20 + j] = (int8_t)v;
            if (v < min_val) min_val = v;
        }
    }
    sc->bias = (min_val < 0) ? -min_val : 0;
}

/*
 * Exact scalar Gotoh local Smith-Waterman with optional full traceback CIGAR.
 * Backpointer encoding per cell (i * qlen + j):
 *   bits 0..1: H source (0=stop, 1=diag M, 2=E/gap-in-query(D), 3=F/gap-in-target(I))
 *   bit 2: E came from E_prev (extend) vs H_prev - gapOE (open)
 *   bit 3: F came from F_prev (extend) vs H_prev - gapOE (open)
 */
sw_cigar_result_t sw_scalar_align_cigar(
    const uint8_t *query, int32_t qlen,
    const uint8_t *target, int32_t tlen,
    const sw_scoring_t *sc,
    int with_cigar
) {
    sw_cigar_result_t out;
    memset(&out, 0, sizeof(out));
    out.query_end = -1;
    out.target_end = -1;
    if (qlen <= 0 || tlen <= 0) return out;

    const int32_t alpha = sc->alpha_size;
    const int32_t gapOE = sc->gap_open_only + sc->gap_ext;
    const int32_t gapE = sc->gap_ext;

    int32_t *H = (int32_t *)glorp_calloc((size_t)(qlen + 1), sizeof(int32_t));
    int32_t *F = (int32_t *)glorp_calloc((size_t)(qlen + 1), sizeof(int32_t));
    int32_t *E = (int32_t *)glorp_calloc((size_t)(qlen + 1), sizeof(int32_t));
    uint8_t *bt = with_cigar ? (uint8_t *)glorp_calloc((size_t)tlen * (size_t)qlen, 1) : NULL;

    int32_t best_score = 0;
    int32_t best_i = -1;
    int32_t best_j = -1;

    for (int32_t i = 0; i < tlen; i++) {
        const int8_t *srow = sc->mat + (int32_t)target[i] * alpha;
        int32_t h_diag = 0;
        int32_t f_cur = 0;

        for (int32_t j = 0; j < qlen; j++) {
            int32_t h_up = H[j + 1];
            int32_t e_open = h_up - gapOE;
            int32_t e_ext = E[j + 1] - gapE;
            int32_t e_val = (e_ext > e_open) ? e_ext : e_open;
            if (e_val < 0) e_val = 0;
            E[j + 1] = e_val;

            int32_t f_open = H[j] - gapOE;
            int32_t f_ext = f_cur - gapE;
            int32_t f_val = (f_ext > f_open) ? f_ext : f_open;
            if (f_val < 0) f_val = 0;
            f_cur = f_val;
            F[j + 1] = f_val;

            int32_t m_val = h_diag + (int32_t)srow[query[j]];
            int32_t h_val = m_val;
            uint8_t src = 1;
            if (e_val > h_val) { h_val = e_val; src = 2; }
            if (f_val > h_val) { h_val = f_val; src = 3; }
            if (h_val <= 0) { h_val = 0; src = 0; }

            if (bt) {
                uint8_t flags = src;
                if (e_ext > e_open) flags |= 4;
                if (f_ext > f_open) flags |= 8;
                bt[(size_t)i * (size_t)qlen + (size_t)j] = flags;
            }

            h_diag = h_up;
            H[j + 1] = h_val;

            if (h_val > best_score) {
                best_score = h_val;
                best_i = i;
                best_j = j;
            }
        }
    }

    out.score = best_score;
    out.target_end = best_i;
    out.query_end = best_j;

    if (bt && best_score > 0) {
        int32_t ci = best_i;
        int32_t cj = best_j;
        int state = 0; /* 0=H, 1=E(D in query / target consumes), 2=F(I in query / query consumes) */
        uint8_t ops[2048];
        int nops = 0;

        while (ci >= 0 && cj >= 0 && nops < 2048) {
            uint8_t flags = bt[(size_t)ci * (size_t)qlen + (size_t)cj];
            if (state == 0) {
                uint8_t src = flags & 3;
                if (src == 0) break;
                if (src == 1) {
                    ops[nops++] = 0; /* M */
                    out.target_begin = ci;
                    out.query_begin = cj;
                    ci--;
                    cj--;
                } else if (src == 2) {
                    state = 1;
                } else {
                    state = 2;
                }
            } else if (state == 1) {
                ops[nops++] = 2; /* D (consumes target) */
                out.target_begin = ci;
                if ((flags & 4) == 0) state = 0;
                ci--;
            } else {
                ops[nops++] = 1; /* I (consumes query) */
                out.query_begin = cj;
                if ((flags & 8) == 0) state = 0;
                cj--;
            }
        }

        /* Run-length encode reversed ops into CIGAR */
        int c_len = 0;
        for (int k = nops - 1; k >= 0; k--) {
            uint32_t op = ops[k];
            if (c_len > 0 && (out.cigar[c_len - 1] & 0xFu) == op) {
                out.cigar[c_len - 1] += (1u << 4);
            } else if (c_len < 1024) {
                out.cigar[c_len++] = (1u << 4) | op;
            }
        }
        out.cigar_len = c_len;
    }

    if (bt) glorp_free(bt);
    glorp_free(E);
    glorp_free(F);
    glorp_free(H);
    return out;
}
