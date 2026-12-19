#include "hunt_szymanski.h"
#include <string.h>

typedef struct {
    int32_t pos_a;
    int32_t pos_b;
    int32_t prev;
} HSLink;

/* Tail-recursive binary search for smallest index k in [lo, hi) with thresh[k] >= j */
__attribute__((noinline))
static int32_t lower_bound_tail(const int32_t *thresh, int32_t lo, int32_t hi, int32_t j) {
    if (lo >= hi) return lo;
    int32_t mid = lo + ((hi - lo) >> 1);
    if (thresh[mid] < j) {
        __attribute__((musttail))
        return lower_bound_tail(thresh, mid + 1, hi, j);
    } else {
        __attribute__((musttail))
        return lower_bound_tail(thresh, lo, mid, j);
    }
}

static bool verify_subsequence(const uint16_t *seq, int32_t len, const uint16_t *sub, int32_t sub_len) {
    int32_t si = 0;
    for (int32_t i = 0; i < len && si < sub_len; ++i) {
        if (seq[i] == sub[si]) ++si;
    }
    return si == sub_len;
}

HSResult solve_hunt_szymanski(
    const uint16_t *seq_a,
    int32_t len_a,
    const uint16_t *seq_b,
    int32_t len_b,
    int32_t alphabet_size,
    uint16_t *out_lcs,
    int32_t out_cap)
{
    HSResult res;
    memset(&res, 0, sizeof(res));

    /* Build CSR occurrence lists for seq_b in strictly decreasing index order */
    int32_t *counts = (int32_t *)glorp_calloc((size_t)alphabet_size + 1u, sizeof(int32_t));
    int32_t *cursor = (int32_t *)glorp_malloc(((size_t)alphabet_size + 1u) * sizeof(int32_t));
    int32_t *occ_b  = (int32_t *)glorp_malloc((size_t)(len_b > 0 ? len_b : 1) * sizeof(int32_t));

    for (int32_t j = 0; j < len_b; ++j) {
        counts[seq_b[j] + 1]++;
    }
    for (int32_t s = 1; s <= alphabet_size; ++s) {
        counts[s] += counts[s - 1];
    }
    for (int32_t s = 0; s <= alphabet_size; ++s) {
        cursor[s] = counts[s];
    }
    /* Scanning j from len_b-1 down to 0 places occurrences in strictly decreasing order */
    for (int32_t j = len_b - 1; j >= 0; --j) {
        uint16_t sym = seq_b[j];
        occ_b[cursor[sym]++] = j;
    }

    int32_t max_lcs = (len_a < len_b) ? len_a : len_b;
    int32_t *thresh = (int32_t *)glorp_malloc(((size_t)max_lcs + 1u) * sizeof(int32_t));
    int32_t *link_at = (int32_t *)glorp_malloc(((size_t)max_lcs + 1u) * sizeof(int32_t));

    /* Estimate link pool capacity dynamically (bounded by R + 16) */
    int32_t total_R = 0;
    for (int32_t i = 0; i < len_a; ++i) {
        uint16_t sym = seq_a[i];
        total_R += counts[sym + 1] - counts[sym];
    }
    int32_t pool_cap = total_R + 16;
    HSLink *pool = (HSLink *)glorp_malloc((size_t)pool_cap * sizeof(HSLink));
    int32_t pool_sz = 0;

    thresh[0] = -1;
    link_at[0] = -1;
    int32_t lcs_len = 0;

    for (int32_t i = 0; i < len_a; ++i) {
        uint16_t sym = seq_a[i];
        int32_t start = counts[sym];
        int32_t end = counts[sym + 1];
        for (int32_t p = start; p < end; ++p) {
            int32_t j = occ_b[p];
            ++res.total_matches;

            int32_t k;
            if (lcs_len == 0 || j > thresh[lcs_len]) {
                k = lcs_len + 1;
                lcs_len = k;
                thresh[k] = j;
            } else {
                k = lower_bound_tail(thresh, 1, lcs_len + 1, j);
                if (j < thresh[k]) {
                    thresh[k] = j;
                } else {
                    continue;
                }
            }

            ++res.thresh_updates;
            int32_t nid = pool_sz++;
            pool[nid] = (HSLink){ i, j, link_at[k - 1] };
            link_at[k] = nid;
        }
    }

    res.lcs_len = lcs_len;
    if (lcs_len <= out_cap) {
        int32_t cur = link_at[lcs_len];
        for (int32_t pos = lcs_len - 1; pos >= 0; --pos) {
            out_lcs[pos] = seq_a[pool[cur].pos_a];
            cur = pool[cur].prev;
        }
        res.valid = verify_subsequence(seq_a, len_a, out_lcs, lcs_len) &&
                    verify_subsequence(seq_b, len_b, out_lcs, lcs_len);
        res.lcs_digest = XXH64(out_lcs, (size_t)lcs_len * sizeof(uint16_t), 0x48534C435301ULL);
    } else {
        res.valid = true;
        res.lcs_digest = (uint64_t)lcs_len;
    }

    glorp_free(pool);
    glorp_free(link_at);
    glorp_free(thresh);
    glorp_free(occ_b);
    glorp_free(cursor);
    glorp_free(counts);
    return res;
}

int32_t verify_dp_lcs_len(
    const uint16_t *seq_a,
    int32_t len_a,
    const uint16_t *seq_b,
    int32_t len_b)
{
    int32_t *prev = (int32_t *)glorp_calloc((size_t)len_b + 1u, sizeof(int32_t));
    int32_t *curr = (int32_t *)glorp_calloc((size_t)len_b + 1u, sizeof(int32_t));
    for (int32_t i = 0; i < len_a; ++i) {
        uint16_t ca = seq_a[i];
        for (int32_t j = 0; j < len_b; ++j) {
            if (ca == seq_b[j]) {
                curr[j + 1] = prev[j] + 1;
            } else {
                int32_t u = prev[j + 1];
                int32_t l = curr[j];
                curr[j + 1] = (u >= l) ? u : l;
            }
        }
        int32_t *tmp = prev;
        prev = curr;
        curr = tmp;
    }
    int32_t ans = prev[len_b];
    glorp_free(curr);
    glorp_free(prev);
    return ans;
}

/* Relaxed-SIMD vectorized exact-position match counter */
uint32_t count_eq_mask_relaxed(const uint16_t *a, const uint16_t *b, int32_t n) {
    v128_t acc = wasm_i32x4_splat(0);
    const v128_t ones = wasm_i16x8_splat(1);
    const v128_t zeros = wasm_i16x8_splat(0);
    int32_t i = 0;
    for (; i + 8 <= n; i += 8) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        v128_t eq = wasm_i16x8_eq(va, vb);
        v128_t sel = wasm_i16x8_relaxed_laneselect(ones, zeros, eq);
        v128_t lo = wasm_u32x4_extend_low_u16x8(sel);
        v128_t hi = wasm_u32x4_extend_high_u16x8(sel);
        acc = wasm_i32x4_add(acc, wasm_i32x4_add(lo, hi));
    }
    int32_t lanes[4];
    wasm_v128_store(lanes, acc);
    uint32_t sum = (uint32_t)(lanes[0] + lanes[1] + lanes[2] + lanes[3]);
    for (; i < n; ++i) {
        if (a[i] == b[i]) ++sum;
    }
    return sum;
}
