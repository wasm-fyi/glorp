#include "gotoh.hpp"
#include "glorp_shim.h"

namespace gotoh {

static constexpr int32_t NEG_INF = -1000000000;

enum StateKind : uint8_t {
    STATE_M = 0,
    STATE_I = 1,
    STATE_D = 2,
};

static inline bool is_purine(char c) {
    return c == 'A' || c == 'G';
}

static inline int32_t subst_score(char a, char b, const ScoringParams &p) {
    if (a == b) return p.match;
    return (is_purine(a) == is_purine(b)) ? p.transition : p.transversion;
}

static inline int32_t max2(int32_t a, int32_t b) {
    return a > b ? a : b;
}

static inline int32_t max3(int32_t a, int32_t b, int32_t c, uint8_t &which) {
    if (a >= b && a >= c) {
        which = STATE_M;
        return a;
    }
    if (b >= c) {
        which = STATE_I;
        return b;
    }
    which = STATE_D;
    return c;
}

AlignResult align_gotoh(
    const char *seq_a, size_t len_a,
    const char *seq_b, size_t len_b,
    const ScoringParams &params,
    AlignMode mode) {
    const size_t rows = len_a + 1;
    const size_t cols = len_b + 1;
    const size_t cells = rows * cols;

    int32_t *M = static_cast<int32_t *>(glorp_malloc(cells * sizeof(int32_t)));
    int32_t *I = static_cast<int32_t *>(glorp_malloc(cells * sizeof(int32_t)));
    int32_t *D = static_cast<int32_t *>(glorp_malloc(cells * sizeof(int32_t)));
    char *ops_rev = static_cast<char *>(glorp_malloc((len_a + len_b + 4) * sizeof(char)));
    CigarOp *cigar = static_cast<CigarOp *>(glorp_malloc((len_a + len_b + 4) * sizeof(CigarOp)));

    auto idx = [cols](size_t i, size_t j) -> size_t { return i * cols + j; };

    M[0] = 0;
    I[0] = NEG_INF;
    D[0] = NEG_INF;

    for (size_t i = 1; i < rows; ++i) {
        M[idx(i, 0)] = NEG_INF;
        I[idx(i, 0)] = -(params.gap_open + static_cast<int32_t>(i) * params.gap_extend);
        D[idx(i, 0)] = NEG_INF;
    }

    for (size_t j = 1; j < cols; ++j) {
        M[idx(0, j)] = (mode == AlignMode::SemiGlobalFit) ? 0 : NEG_INF;
        I[idx(0, j)] = NEG_INF;
        D[idx(0, j)] = (mode == AlignMode::SemiGlobalFit)
            ? NEG_INF
            : -(params.gap_open + static_cast<int32_t>(j) * params.gap_extend);
    }

    const int32_t open_ext = params.gap_open + params.gap_extend;

    for (size_t i = 1; i < rows; ++i) {
        const char ca = seq_a[i - 1];
        const size_t row_off = i * cols;
        const size_t prev_off = (i - 1) * cols;
        for (size_t j = 1; j < cols; ++j) {
            // I[i][j]: seq_a[i-1] aligned to gap in seq_b
            int32_t i_from_m = M[prev_off + j] - open_ext;
            int32_t i_from_i = I[prev_off + j] - params.gap_extend;
            int32_t i_from_d = D[prev_off + j] - open_ext;
            int32_t best_i = max2(i_from_m, max2(i_from_i, i_from_d));
            I[row_off + j] = best_i;

            // D[i][j]: gap in seq_a aligned to seq_b[j-1]
            int32_t d_from_m = M[row_off + (j - 1)] - open_ext;
            int32_t d_from_d = D[row_off + (j - 1)] - params.gap_extend;
            int32_t d_from_i = I[row_off + (j - 1)] - open_ext;
            int32_t best_d = max2(d_from_m, max2(d_from_d, d_from_i));
            D[row_off + j] = best_d;

            // M[i][j]: seq_a[i-1] aligned to seq_b[j-1]
            uint8_t dummy = 0;
            int32_t best_prev = max3(
                M[prev_off + (j - 1)],
                I[prev_off + (j - 1)],
                D[prev_off + (j - 1)],
                dummy);
            M[row_off + j] = (best_prev <= NEG_INF / 2)
                ? NEG_INF
                : best_prev + subst_score(ca, seq_b[j - 1], params);
        }
    }

    size_t cur_i = len_a;
    size_t cur_j = len_b;
    uint8_t cur_state = STATE_M;
    int32_t best_score = NEG_INF;

    if (mode == AlignMode::Global) {
        best_score = max3(M[idx(len_a, len_b)], I[idx(len_a, len_b)], D[idx(len_a, len_b)], cur_state);
    } else {
        for (size_t j = 0; j < cols; ++j) {
            uint8_t st = STATE_M;
            int32_t sc = max3(M[idx(len_a, j)], I[idx(len_a, j)], D[idx(len_a, j)], st);
            if (sc > best_score) {
                best_score = sc;
                cur_j = j;
                cur_state = st;
            }
        }
    }

    const uint32_t ref_end = static_cast<uint32_t>(cur_j);
    size_t op_len = 0;

    while (cur_i > 0 || (mode == AlignMode::Global && cur_j > 0)) {
        if (cur_state == STATE_M) {
            if (cur_i == 0 || cur_j == 0) break;
            char ca = seq_a[cur_i - 1];
            char cb = seq_b[cur_j - 1];
            ops_rev[op_len++] = (ca == cb) ? '=' : 'X';
            int32_t sc = subst_score(ca, cb, params);
            int32_t target = M[idx(cur_i, cur_j)] - sc;
            --cur_i;
            --cur_j;
            if (M[idx(cur_i, cur_j)] == target) {
                cur_state = STATE_M;
            } else if (I[idx(cur_i, cur_j)] == target) {
                cur_state = STATE_I;
            } else {
                cur_state = STATE_D;
            }
        } else if (cur_state == STATE_I) {
            ops_rev[op_len++] = 'I';
            int32_t cur_v = I[idx(cur_i, cur_j)];
            --cur_i;
            if (I[idx(cur_i, cur_j)] - params.gap_extend == cur_v) {
                cur_state = STATE_I;
            } else if (M[idx(cur_i, cur_j)] - open_ext == cur_v) {
                cur_state = STATE_M;
            } else {
                cur_state = STATE_D;
            }
        } else {
            ops_rev[op_len++] = 'D';
            int32_t cur_v = D[idx(cur_i, cur_j)];
            --cur_j;
            if (D[idx(cur_i, cur_j)] - params.gap_extend == cur_v) {
                cur_state = STATE_D;
            } else if (M[idx(cur_i, cur_j)] - open_ext == cur_v) {
                cur_state = STATE_M;
            } else {
                cur_state = STATE_I;
            }
        }
    }

    const uint32_t ref_start = static_cast<uint32_t>(cur_j);

    // Run-length encode into forward CIGAR and validate score & reconstruction
    uint32_t cigar_cnt = 0;
    uint32_t matches = 0;
    uint32_t mismatches = 0;
    uint32_t gap_opens = 0;
    uint32_t gap_exts = 0;
    int32_t rescore = 0;
    size_t pa = 0;
    size_t pb = ref_start;
    char prev_gap = 0;
    bool ok = true;

    for (size_t k = op_len; k > 0; --k) {
        char op = ops_rev[k - 1];
        if (cigar_cnt > 0 && cigar[cigar_cnt - 1].op == op) {
            cigar[cigar_cnt - 1].len++;
        } else {
            cigar[cigar_cnt++] = CigarOp{1, op, 0};
        }

        if (op == '=' || op == 'X') {
            if (pa >= len_a || pb >= len_b) {
                ok = false;
                break;
            }
            if ((op == '=') != (seq_a[pa] == seq_b[pb])) {
                ok = false;
            }
            rescore += subst_score(seq_a[pa], seq_b[pb], params);
            if (op == '=') ++matches;
            else ++mismatches;
            ++pa;
            ++pb;
            prev_gap = 0;
        } else if (op == 'I') {
            if (pa >= len_a) {
                ok = false;
                break;
            }
            if (prev_gap != 'I') {
                rescore -= open_ext;
                ++gap_opens;
            } else {
                rescore -= params.gap_extend;
            }
            ++gap_exts;
            ++pa;
            prev_gap = 'I';
        } else { // 'D'
            if (pb >= len_b) {
                ok = false;
                break;
            }
            if (prev_gap != 'D') {
                rescore -= open_ext;
                ++gap_opens;
            } else {
                rescore -= params.gap_extend;
            }
            ++gap_exts;
            ++pb;
            prev_gap = 'D';
        }
    }

    if (pa != len_a || pb != ref_end || rescore != best_score) {
        ok = false;
    }

    glorp_free(M);
    glorp_free(I);
    glorp_free(D);
    glorp_free(ops_rev);

    return AlignResult{
        best_score,
        rescore,
        matches,
        mismatches,
        gap_opens,
        gap_exts,
        cigar_cnt,
        ref_start,
        ref_end,
        ok,
        cigar,
    };
}

} // namespace gotoh
