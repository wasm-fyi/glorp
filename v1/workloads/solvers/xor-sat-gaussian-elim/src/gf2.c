#include "xor_sat.h"

static inline int row_popcount(const XorRow *r, int n_words, int *first_var) {
    int cnt = 0;
    int fv = -1;
    for (int w = 0; w < n_words; w++) {
        uint64_t word = r->words[w];
        if (word) {
            if (fv < 0) {
                fv = (w << 6) + __builtin_ctzll(word);
            }
            cnt += __builtin_popcountll(word);
        }
    }
    if (first_var) *first_var = fv;
    return cnt;
}

static inline void row_clear_bit(XorRow *r, int col) {
    r->words[col >> 6] &= ~(1ULL << (col & 63));
}

void gf2_substitute_assigned(Gf2Matrix *m, const int8_t *assign, int n_vars) {
    for (int r = 0; r < m->n_rows; r++) {
        XorRow *row = &m->rows[r];
        for (int w = 0; w < m->n_words; w++) {
            uint64_t word = row->words[w];
            while (word) {
                int bit = __builtin_ctzll(word);
                int v = (w << 6) + bit;
                if (v < n_vars && assign[v] >= 0) {
                    row_clear_bit(row, v);
                    row->rhs ^= (uint8_t)assign[v];
                }
                word &= word - 1;
            }
        }
    }
}

/*
 * Performs full bit-packed GF(2) Reduced Row Echelon Form (RREF) elimination.
 * Returns:
 *   -1 if a 0 == 1 parity contradiction is detected,
 *    0 otherwise (with any unit variables x_v = rhs written to out_unit_vars/vals).
 */
int gf2_rref_and_extract(
    Gf2Matrix *m,
    const int8_t *assign,
    int8_t *out_unit_vals,
    int *out_unit_vars,
    int *out_unit_cnt,
    uint64_t *row_xors
) {
    *out_unit_cnt = 0;
    int n_rows = m->n_rows;
    int n_words = m->n_words;
    int pivot_row = 0;

    for (int w = 0; w < n_words && pivot_row < n_rows; w++) {
        for (int bit = 0; bit < 64 && pivot_row < n_rows; bit++) {
            uint64_t mask = 1ULL << bit;
            int found = -1;
            for (int r = pivot_row; r < n_rows; r++) {
                if (m->rows[r].words[w] & mask) {
                    found = r;
                    break;
                }
            }
            if (found < 0) continue;

            if (found != pivot_row) {
                XorRow tmp = m->rows[pivot_row];
                m->rows[pivot_row] = m->rows[found];
                m->rows[found] = tmp;
            }

            const XorRow *piv = &m->rows[pivot_row];
            for (int r = 0; r < n_rows; r++) {
                if (r == pivot_row) continue;
                if (m->rows[r].words[w] & mask) {
                    for (int k = 0; k < n_words; k++) {
                        m->rows[r].words[k] ^= piv->words[k];
                    }
                    m->rows[r].rhs ^= piv->rhs;
                    (*row_xors)++;
                }
            }
            pivot_row++;
        }
    }

    /* Compact zero rows, check contradictions (0 == 1), and extract unit equations */
    int write_idx = 0;
    for (int r = 0; r < n_rows; r++) {
        int fv = -1;
        int pc = row_popcount(&m->rows[r], n_words, &fv);
        if (pc == 0) {
            if (m->rows[r].rhs != 0) {
                return -1; /* 0 == 1 GF(2) conflict */
            }
            continue; /* 0 == 0 redundant equation */
        }
        if (pc == 1) {
            if (assign[fv] >= 0) {
                if (assign[fv] != (int8_t)m->rows[r].rhs) {
                    return -1;
                }
            } else {
                out_unit_vars[*out_unit_cnt] = fv;
                out_unit_vals[*out_unit_cnt] = (int8_t)m->rows[r].rhs;
                (*out_unit_cnt)++;
            }
        }
        if (write_idx != r) {
            m->rows[write_idx] = m->rows[r];
        }
        write_idx++;
    }
    m->n_rows = write_idx;
    return 0;
}
