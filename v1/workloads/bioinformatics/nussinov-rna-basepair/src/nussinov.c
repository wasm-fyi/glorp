#include "nussinov.h"
#include "glorp_shim.h"

static inline int32_t tri_idx(int32_t i, int32_t j, int32_t n) {
    /* Packed upper-triangular index for 0 <= i <= j < n */
    int32_t row_off = i * n - ((i * (i - 1)) >> 1);
    return row_off + (j - i);
}

bool rna_can_pair(char a, char b) {
    if ((a == 'A' && b == 'U') || (a == 'U' && b == 'A')) return true;
    if ((a == 'G' && b == 'C') || (a == 'C' && b == 'G')) return true;
    if ((a == 'G' && b == 'U') || (a == 'U' && b == 'G')) return true;
    return false;
}

typedef struct {
    int32_t i;
    int32_t j;
} Span;

NussinovResult nussinov_fold(
    const char *seq,
    int32_t n,
    int32_t min_loop_len,
    char *out_dot_bracket
) {
    NussinovResult res = {0, 0, false};
    if (n <= 0 || !seq || !out_dot_bracket) return res;

    for (int32_t i = 0; i < n; i++) {
        out_dot_bracket[i] = '.';
    }
    out_dot_bracket[n] = '\0';

    int32_t tri_cells = (n * (n + 1)) >> 1;
    int32_t *dp = (int32_t *)glorp_calloc((size_t)tri_cells, sizeof(int32_t));
    int16_t *choice = (int16_t *)glorp_malloc((size_t)tri_cells * sizeof(int16_t));
    Span *stack = (Span *)glorp_malloc((size_t)(2 * n + 8) * sizeof(Span));
    int32_t *open_stack = (int32_t *)glorp_malloc((size_t)(n + 4) * sizeof(int32_t));
    if (!dp || !choice || !stack || !open_stack) return res;

    for (int32_t k = 0; k < tri_cells; k++) {
        choice[k] = -1;
    }

    /* Upper-triangular O(n^3) Nussinov DP fill by diagonal span length */
    for (int32_t span = min_loop_len + 1; span < n; span++) {
        for (int32_t i = 0; i + span < n; i++) {
            int32_t j = i + span;
            int32_t idx_ij = tri_idx(i, j, n);

            int32_t best = dp[tri_idx(i, j - 1, n)];
            int16_t best_ch = -1; /* j unpaired */

            int32_t v_skip_i = dp[tri_idx(i + 1, j, n)];
            if (v_skip_i > best) {
                best = v_skip_i;
                best_ch = -2; /* i unpaired */
            }

            if (rna_can_pair(seq[i], seq[j])) {
                int32_t inner = (i + 1 <= j - 1) ? dp[tri_idx(i + 1, j - 1, n)] : 0;
                int32_t v_pair = 1 + inner;
                if (v_pair > best) {
                    best = v_pair;
                    best_ch = -3; /* (i, j) base pair */
                }
            }

            /* Bifurcation k in (i + 1 .. j - 1) */
            for (int32_t k = i + 1; k < j; k++) {
                int32_t v_bif = dp[tri_idx(i, k, n)] + dp[tri_idx(k + 1, j, n)];
                if (v_bif > best) {
                    best = v_bif;
                    best_ch = (int16_t)k;
                }
            }

            dp[idx_ij] = best;
            choice[idx_ij] = best_ch;
        }
    }

    res.max_pairs = dp[tri_idx(0, n - 1, n)];

    /* Iterative stack traceback */
    int32_t sp = 0;
    stack[sp++] = (Span){0, n - 1};
    int32_t traced_pairs = 0;

    while (sp > 0) {
        Span cur = stack[--sp];
        int32_t i = cur.i;
        int32_t j = cur.j;
        if (j - i <= min_loop_len) continue;

        int16_t ch = choice[tri_idx(i, j, n)];
        if (ch == -1) {
            stack[sp++] = (Span){i, j - 1};
        } else if (ch == -2) {
            stack[sp++] = (Span){i + 1, j};
        } else if (ch == -3) {
            out_dot_bracket[i] = '(';
            out_dot_bracket[j] = ')';
            traced_pairs++;
            stack[sp++] = (Span){i + 1, j - 1};
        } else {
            int32_t k = (int32_t)ch;
            stack[sp++] = (Span){k + 1, j};
            stack[sp++] = (Span){i, k};
        }
    }

    /* Validate balanced non-crossing dot-bracket output & hairpin loop length */
    int32_t osp = 0;
    int32_t verified_pairs = 0;
    int32_t hairpins = 0;
    bool saw_open_since_close = false;

    for (int32_t pos = 0; pos < n; pos++) {
        char c = out_dot_bracket[pos];
        if (c == '(') {
            open_stack[osp++] = pos;
            saw_open_since_close = true;
        } else if (c == ')') {
            if (osp <= 0) return res;
            int32_t partner = open_stack[--osp];
            if (pos - partner <= min_loop_len) return res;
            if (!rna_can_pair(seq[partner], seq[pos])) return res;
            if (saw_open_since_close) {
                hairpins++;
                saw_open_since_close = false;
            }
            verified_pairs++;
        }
    }

    if (osp != 0 || traced_pairs != res.max_pairs || verified_pairs != res.max_pairs) {
        return res;
    }

    res.hairpin_count = hairpins;
    res.valid = true;
    return res;
}
