#include "sw.h"
#include "glorp_shim.h"

#define TB_STOP    0u
#define TB_DIAG    1u
#define TB_FROM_E  2u
#define TB_FROM_F  3u
#define TB_E_EXT   4u
#define TB_F_EXT   8u

#define NEG_INF    (-100000000)

int sw_align_local(
    const char *query, int32_t qlen,
    const char *target, int32_t tlen,
    int32_t gap_open, int32_t gap_extend,
    SwAlignment *out
) {
    int32_t rows = qlen + 1;
    int32_t cols = tlen + 1;
    size_t mat_elems = (size_t)rows * (size_t)cols;

    int32_t *H = (int32_t *)glorp_malloc(mat_elems * sizeof(int32_t));
    int32_t *E = (int32_t *)glorp_malloc(mat_elems * sizeof(int32_t));
    int32_t *F = (int32_t *)glorp_malloc(mat_elems * sizeof(int32_t));
    uint8_t *TB = (uint8_t *)glorp_malloc(mat_elems);
    if (!H || !E || !F || !TB) return -1;

    int32_t q_idx[MAX_PROT_LEN];
    int32_t t_idx[MAX_PROT_LEN];
    for (int32_t i = 0; i < qlen; i++) q_idx[i] = blosum62_aa_index((uint8_t)query[i]);
    for (int32_t j = 0; j < tlen; j++) t_idx[j] = blosum62_aa_index((uint8_t)target[j]);

    for (int32_t j = 0; j < cols; j++) {
        H[j] = 0;
        E[j] = NEG_INF;
        F[j] = NEG_INF;
        TB[j] = TB_STOP;
    }
    for (int32_t i = 0; i < rows; i++) {
        H[i * cols] = 0;
        E[i * cols] = NEG_INF;
        F[i * cols] = NEG_INF;
        TB[i * cols] = TB_STOP;
    }

    int32_t gap_init = gap_open + gap_extend;
    int32_t best_score = 0;
    int32_t best_i = 0;
    int32_t best_j = 0;

    for (int32_t i = 1; i <= qlen; i++) {
        uint8_t qa = (uint8_t)query[i - 1];
        (void)q_idx[i - 1];
        int32_t row_off = i * cols;
        int32_t prev_off = (i - 1) * cols;

        for (int32_t j = 1; j <= tlen; j++) {
            int32_t sub = blosum62_score(qa, (uint8_t)target[j - 1]);

            int32_t e_from_h = H[row_off + j - 1] - gap_init;
            int32_t e_from_e = E[row_off + j - 1] - gap_extend;
            int32_t e_val = e_from_h;
            uint8_t tb = 0;
            if (e_from_e >= e_from_h) {
                e_val = e_from_e;
                tb |= TB_E_EXT;
            }
            E[row_off + j] = e_val;

            int32_t f_from_h = H[prev_off + j] - gap_init;
            int32_t f_from_f = F[prev_off + j] - gap_extend;
            int32_t f_val = f_from_h;
            if (f_from_f >= f_from_h) {
                f_val = f_from_f;
                tb |= TB_F_EXT;
            }
            F[row_off + j] = f_val;

            int32_t diag = H[prev_off + j - 1] + sub;
            int32_t h_val = 0;
            uint8_t h_dir = TB_STOP;
            if (diag > h_val) { h_val = diag; h_dir = TB_DIAG; }
            if (e_val > h_val) { h_val = e_val; h_dir = TB_FROM_E; }
            if (f_val > h_val) { h_val = f_val; h_dir = TB_FROM_F; }

            H[row_off + j] = h_val;
            TB[row_off + j] = tb | h_dir;

            if (h_val > best_score) {
                best_score = h_val;
                best_i = i;
                best_j = j;
            }
        }
    }

    /* Traceback from (best_i, best_j) until H == 0 */
    uint8_t rev_ops[MAX_PROT_LEN * 2];
    int32_t op_cnt = 0;
    int32_t identities = 0;
    int32_t positives = 0;
    int32_t gaps = 0;
    int32_t gap_opens = 0;

    int32_t ci = best_i;
    int32_t cj = best_j;
    int state = 0; /* 0 = H, 1 = E, 2 = F */

    while (ci > 0 && cj > 0 && op_cnt < MAX_PROT_LEN * 2) {
        uint8_t tb = TB[ci * cols + cj];
        if (state == 0) {
            uint8_t dir = tb & 3u;
            if (dir == TB_STOP) break;
            if (dir == TB_DIAG) {
                uint8_t qa = (uint8_t)query[ci - 1];
                uint8_t ta = (uint8_t)target[cj - 1];
                if (qa == ta) identities++;
                if (blosum62_score(qa, ta) > 0) positives++;
                rev_ops[op_cnt++] = 'M';
                ci--;
                cj--;
            } else if (dir == TB_FROM_E) {
                gap_opens++;
                state = 1;
            } else {
                gap_opens++;
                state = 2;
            }
        } else if (state == 1) {
            rev_ops[op_cnt++] = 'I';
            gaps++;
            cj--;
            if ((tb & TB_E_EXT) == 0) state = 0;
        } else {
            rev_ops[op_cnt++] = 'D';
            gaps++;
            ci--;
            if ((tb & TB_F_EXT) == 0) state = 0;
        }
    }

    out->score = best_score;
    out->q_start = ci;
    out->q_end = best_i;
    out->t_start = cj;
    out->t_end = best_j;
    out->aln_len = op_cnt;
    out->identities = identities;
    out->positives = positives;
    out->gaps = gaps;
    out->gap_opens = gap_opens;

    for (int32_t k = 0; k < op_cnt; k++) {
        out->ops[k] = rev_ops[op_cnt - 1 - k];
    }

    glorp_free(TB);
    glorp_free(F);
    glorp_free(E);
    glorp_free(H);
    return 0;
}

int32_t sw_verify_score(
    const char *query, const char *target,
    const SwAlignment *aln,
    int32_t gap_open, int32_t gap_extend
) {
    int32_t qi = aln->q_start;
    int32_t tj = aln->t_start;
    int32_t total = 0;
    uint8_t prev = 0;

    for (int32_t k = 0; k < aln->aln_len; k++) {
        uint8_t op = aln->ops[k];
        if (op == 'M') {
            total += blosum62_score((uint8_t)query[qi], (uint8_t)target[tj]);
            qi++;
            tj++;
        } else if (op == 'I') {
            total -= (prev == 'I') ? gap_extend : (gap_open + gap_extend);
            tj++;
        } else if (op == 'D') {
            total -= (prev == 'D') ? gap_extend : (gap_open + gap_extend);
            qi++;
        }
        prev = op;
    }
    return total;
}
