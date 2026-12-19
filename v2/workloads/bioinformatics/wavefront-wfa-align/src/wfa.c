#include "wfa.h"
#include "glorp_shim.h"
#include <string.h>

typedef struct {
    uint8_t *base;
    size_t cap;
    size_t off;
} wfa_arena_t;

static int32_t *arena_alloc_i32(wfa_arena_t *ar, int32_t count) {
    size_t bytes = (size_t)count * sizeof(int32_t);
    size_t aligned = (ar->off + 15u) & ~(size_t)15u;
    if (aligned + bytes > ar->cap) return NULL;
    int32_t *p = (int32_t *)(ar->base + aligned);
    ar->off = aligned + bytes;
    return p;
}

static inline int32_t wf_get(const wfa_wavefront_t *wf, int32_t k) {
    if (!wf || !wf->offsets || k < wf->lo || k > wf->hi) return WFA_NULL;
    return wf->offsets[k - wf->lo];
}

static inline int32_t max2(int32_t a, int32_t b) { return a > b ? a : b; }
static inline int32_t max3(int32_t a, int32_t b, int32_t c) { return max2(a, max2(b, c)); }
static inline int32_t min2(int32_t a, int32_t b) { return a < b ? a : b; }

static void wf_extend_simd(
    wfa_wavefront_t *wf,
    const uint8_t *pattern, int32_t plen,
    const uint8_t *text, int32_t tlen
) {
    if (!wf || !wf->offsets) return;
    for (int32_t k = wf->lo; k <= wf->hi; k++) {
        int32_t h = wf->offsets[k - wf->lo];
        if (h < 0) continue;
        int32_t v = h - k;
        if (h > tlen || v < 0 || v > plen) {
            wf->offsets[k - wf->lo] = WFA_NULL;
            continue;
        }
        int32_t rem_t = tlen - h;
        int32_t rem_p = plen - v;
        int32_t rem = rem_t < rem_p ? rem_t : rem_p;
        if (rem > 0) {
            h += wfa_lcp_simd(pattern + v, text + h, rem);
        }
        wf->offsets[k - wf->lo] = h;
    }
}

static void wfa_backtrace(
    wfa_wavefront_t *M_arr,
    wfa_wavefront_t *I_arr,
    wfa_wavefront_t *D_arr,
    int32_t s_final,
    const uint8_t *pattern, int32_t plen,
    const uint8_t *text, int32_t tlen,
    const wfa_penalties_t *pen,
    uint32_t *cigar_out, int32_t cigar_cap,
    int32_t *out_cigar_len
) {
    enum { COMP_M = 0, COMP_I = 1, COMP_D = 2 };
    int32_t s = s_final;
    int32_t k = tlen - plen;
    int32_t h = tlen;
    int comp = COMP_M;

    const int32_t x = pen->mismatch;
    const int32_t oe = pen->gap_open + pen->gap_ext;
    const int32_t e = pen->gap_ext;

    /* Temporary uncompressed op buffer (max plen + tlen) */
    int32_t max_ops = plen + tlen + 4;
    uint8_t *ops = (uint8_t *)glorp_malloc((size_t)max_ops);
    int32_t nops = 0;

    while (s > 0 || k != 0 || h > 0 || comp != COMP_M) {
        if (comp == COMP_M) {
            int32_t h_sub = (s >= x) ? wf_get(&M_arr[s - x], k) : WFA_NULL;
            int32_t h_sub_next = (h_sub >= 0) ? (h_sub + 1) : WFA_NULL;
            int32_t h_ins = wf_get(&I_arr[s], k);
            int32_t h_del = wf_get(&D_arr[s], k);

            int32_t h_pre = max3(h_sub_next, h_ins, h_del);
            if (s == 0 && k == 0 && h_pre < 0) h_pre = 0;

            while (h > h_pre && h > 0 && (h - k) > 0 && nops < max_ops) {
                ops[nops++] = 0; /* '=' */
                h--;
            }

            if (s == 0 && k == 0 && h == 0) {
                break;
            }

            if (h_ins >= 0 && h == h_ins) {
                comp = COMP_I;
            } else if (h_del >= 0 && h == h_del) {
                comp = COMP_D;
            } else {
                /* Mismatch */
                if (nops < max_ops) ops[nops++] = 1; /* 'X' */
                h--;
                s -= x;
            }
        } else if (comp == COMP_I) {
            if (nops < max_ops) ops[nops++] = 2; /* 'I' */
            h--;
            k--;
            int32_t i_ext = (s >= e) ? wf_get(&I_arr[s - e], k) : WFA_NULL;
            if (i_ext >= 0 && i_ext == h) {
                s -= e;
            } else {
                s -= oe;
                comp = COMP_M;
            }
        } else { /* COMP_D */
            if (nops < max_ops) ops[nops++] = 3; /* 'D' */
            k++;
            int32_t d_ext = (s >= e) ? wf_get(&D_arr[s - e], k) : WFA_NULL;
            if (d_ext >= 0 && d_ext == h) {
                s -= e;
            } else {
                s -= oe;
                comp = COMP_M;
            }
        }
    }

    int32_t clen = 0;
    for (int32_t idx = nops - 1; idx >= 0; idx--) {
        uint32_t op = ops[idx];
        if (clen > 0 && (cigar_out[clen - 1] & 0xFu) == op) {
            cigar_out[clen - 1] += (1u << 4);
        } else if (clen < cigar_cap) {
            cigar_out[clen++] = (1u << 4) | op;
        }
    }
    *out_cigar_len = clen;
    glorp_free(ops);
}

wfa_result_t wfa_align(
    const uint8_t *pattern, int32_t plen,
    const uint8_t *text, int32_t tlen,
    const wfa_penalties_t *pen,
    uint8_t *arena_buf, size_t arena_cap,
    uint32_t *cigar_out, int32_t cigar_cap
) {
    wfa_result_t res = {-1, 0, cigar_out, 0};
    wfa_arena_t ar = {arena_buf, arena_cap, 0};

    const int32_t x = pen->mismatch;
    const int32_t o = pen->gap_open;
    const int32_t e = pen->gap_ext;
    const int32_t oe = o + e;

    const int32_t max_score = (plen + tlen) * (oe + x) + 16;
    const int32_t alloc_scores = max_score < 8192 ? max_score : 8192;

    wfa_wavefront_t *M_arr = (wfa_wavefront_t *)glorp_calloc((size_t)alloc_scores, sizeof(wfa_wavefront_t));
    wfa_wavefront_t *I_arr = (wfa_wavefront_t *)glorp_calloc((size_t)alloc_scores, sizeof(wfa_wavefront_t));
    wfa_wavefront_t *D_arr = (wfa_wavefront_t *)glorp_calloc((size_t)alloc_scores, sizeof(wfa_wavefront_t));

    for (int32_t s = 0; s < alloc_scores; s++) {
        M_arr[s].lo = 1; M_arr[s].hi = 0;
        I_arr[s].lo = 1; I_arr[s].hi = 0;
        D_arr[s].lo = 1; D_arr[s].hi = 0;
    }

    /* Base case s = 0 */
    M_arr[0].lo = 0;
    M_arr[0].hi = 0;
    M_arr[0].offsets = arena_alloc_i32(&ar, 1);
    M_arr[0].offsets[0] = 0;
    wf_extend_simd(&M_arr[0], pattern, plen, text, tlen);

    const int32_t k_target = tlen - plen;
    const int32_t off_target = tlen;
    int32_t wf_count = 1;

    if (wf_get(&M_arr[0], k_target) >= off_target) {
        res.score = 0;
        res.num_wavefronts = 1;
        wfa_backtrace(M_arr, I_arr, D_arr, 0, pattern, plen, text, tlen, pen, cigar_out, cigar_cap, &res.cigar_len);
        glorp_free(D_arr); glorp_free(I_arr); glorp_free(M_arr);
        return res;
    }

    for (int32_t s = 1; s < alloc_scores; s++) {
        const wfa_wavefront_t *m_sub = (s >= x) ? &M_arr[s - x] : NULL;
        const wfa_wavefront_t *m_oe  = (s >= oe) ? &M_arr[s - oe] : NULL;
        const wfa_wavefront_t *i_ext = (s >= e) ? &I_arr[s - e] : NULL;
        const wfa_wavefront_t *d_ext = (s >= e) ? &D_arr[s - e] : NULL;

        int has_m = 0;
        int32_t lo = INT32_MAX;
        int32_t hi = INT32_MIN;

        /* Compute I_s diagonal range */
        int has_i = 0;
        int32_t i_lo = INT32_MAX, i_hi = INT32_MIN;
        if (m_oe && m_oe->offsets) {
            i_lo = min2(i_lo, m_oe->lo + 1);
            i_hi = max2(i_hi, m_oe->hi + 1);
            has_i = 1;
        }
        if (i_ext && i_ext->offsets) {
            i_lo = min2(i_lo, i_ext->lo + 1);
            i_hi = max2(i_hi, i_ext->hi + 1);
            has_i = 1;
        }
        if (has_i) {
            if (i_lo < -plen) i_lo = -plen;
            if (i_hi > tlen) i_hi = tlen;
            if (i_lo <= i_hi) {
                I_arr[s].lo = i_lo;
                I_arr[s].hi = i_hi;
                I_arr[s].offsets = arena_alloc_i32(&ar, i_hi - i_lo + 1);
                if (!I_arr[s].offsets) break;
                for (int32_t k = i_lo; k <= i_hi; k++) {
                    int32_t v = max2(wf_get(m_oe, k - 1), wf_get(i_ext, k - 1));
                    I_arr[s].offsets[k - i_lo] = (v >= 0) ? (v + 1) : WFA_NULL;
                }
                lo = min2(lo, i_lo);
                hi = max2(hi, i_hi);
                has_m = 1;
            }
        }

        /* Compute D_s diagonal range */
        int has_d = 0;
        int32_t d_lo = INT32_MAX, d_hi = INT32_MIN;
        if (m_oe && m_oe->offsets) {
            d_lo = min2(d_lo, m_oe->lo - 1);
            d_hi = max2(d_hi, m_oe->hi - 1);
            has_d = 1;
        }
        if (d_ext && d_ext->offsets) {
            d_lo = min2(d_lo, d_ext->lo - 1);
            d_hi = max2(d_hi, d_ext->hi - 1);
            has_d = 1;
        }
        if (has_d) {
            if (d_lo < -plen) d_lo = -plen;
            if (d_hi > tlen) d_hi = tlen;
            if (d_lo <= d_hi) {
                D_arr[s].lo = d_lo;
                D_arr[s].hi = d_hi;
                D_arr[s].offsets = arena_alloc_i32(&ar, d_hi - d_lo + 1);
                if (!D_arr[s].offsets) break;
                for (int32_t k = d_lo; k <= d_hi; k++) {
                    int32_t v = max2(wf_get(m_oe, k + 1), wf_get(d_ext, k + 1));
                    D_arr[s].offsets[k - d_lo] = (v >= 0) ? v : WFA_NULL;
                }
                lo = min2(lo, d_lo);
                hi = max2(hi, d_hi);
                has_m = 1;
            }
        }

        if (m_sub && m_sub->offsets) {
            lo = min2(lo, m_sub->lo);
            hi = max2(hi, m_sub->hi);
            has_m = 1;
        }

        if (!has_m || lo > hi) continue;

        if (lo < -plen) lo = -plen;
        if (hi > tlen) hi = tlen;
        if (lo > hi) continue;

        M_arr[s].lo = lo;
        M_arr[s].hi = hi;
        M_arr[s].offsets = arena_alloc_i32(&ar, hi - lo + 1);
        if (!M_arr[s].offsets) break;

        const wfa_wavefront_t *i_cur = &I_arr[s];
        const wfa_wavefront_t *d_cur = &D_arr[s];
        for (int32_t k = lo; k <= hi; k++) {
            int32_t vm = wf_get(m_sub, k);
            int32_t m_cand = (vm >= 0) ? (vm + 1) : WFA_NULL;
            int32_t i_cand = wf_get(i_cur, k);
            int32_t d_cand = wf_get(d_cur, k);
            M_arr[s].offsets[k - lo] = max3(m_cand, i_cand, d_cand);
        }

        wf_extend_simd(&M_arr[s], pattern, plen, text, tlen);
        wf_count++;

        /* Trim leading/trailing WFA_NULL entries to keep wavefront bands tight */
        while (M_arr[s].lo <= M_arr[s].hi && M_arr[s].offsets[0] < 0) {
            M_arr[s].offsets++;
            M_arr[s].lo++;
        }
        while (M_arr[s].lo <= M_arr[s].hi && M_arr[s].offsets[M_arr[s].hi - M_arr[s].lo] < 0) {
            M_arr[s].hi--;
        }
        if (M_arr[s].lo > M_arr[s].hi) {
            M_arr[s].offsets = NULL;
        }

        if (wf_get(&M_arr[s], k_target) >= off_target) {
            res.score = s;
            res.num_wavefronts = wf_count;
            wfa_backtrace(M_arr, I_arr, D_arr, s, pattern, plen, text, tlen, pen, cigar_out, cigar_cap, &res.cigar_len);
            glorp_free(D_arr); glorp_free(I_arr); glorp_free(M_arr);
            return res;
        }
    }

    glorp_free(D_arr);
    glorp_free(I_arr);
    glorp_free(M_arr);
    return res;
}

int32_t wfa_scalar_gotoh_global(
    const uint8_t *pattern, int32_t plen,
    const uint8_t *text, int32_t tlen,
    const wfa_penalties_t *pen
) {
    const int32_t INF = 100000000;
    const int32_t x = pen->mismatch;
    const int32_t o = pen->gap_open;
    const int32_t e = pen->gap_ext;

    int32_t *M = (int32_t *)glorp_malloc((size_t)(tlen + 1) * sizeof(int32_t));
    int32_t *I = (int32_t *)glorp_malloc((size_t)(tlen + 1) * sizeof(int32_t));
    int32_t *D = (int32_t *)glorp_malloc((size_t)(tlen + 1) * sizeof(int32_t));

    M[0] = 0;
    I[0] = INF;
    D[0] = INF;
    for (int32_t j = 1; j <= tlen; j++) {
        I[j] = o + j * e;
        D[j] = INF;
        M[j] = I[j];
    }

    for (int32_t i = 1; i <= plen; i++) {
        int32_t m_diag = M[0];
        int32_t i_diag = I[0];
        int32_t d_diag = D[0];

        I[0] = INF;
        D[0] = o + i * e;
        M[0] = D[0];

        for (int32_t j = 1; j <= tlen; j++) {
            int32_t prev_m = M[j];
            int32_t prev_i = I[j];
            int32_t prev_d = D[j];

            /* Deletion in pattern (from i-1, j) */
            int32_t d_open = prev_m + o + e;
            int32_t d_ext  = prev_d + e;
            int32_t d_val  = d_open < d_ext ? d_open : d_ext;

            /* Insertion in pattern (from i, j-1) */
            int32_t i_open = M[j - 1] + o + e;
            int32_t i_ext  = I[j - 1] + e;
            int32_t i_val  = i_open < i_ext ? i_open : i_ext;

            int32_t sub = (pattern[i - 1] == text[j - 1]) ? 0 : x;
            int32_t m_best = m_diag;
            if (i_diag < m_best) m_best = i_diag;
            if (d_diag < m_best) m_best = d_diag;
            /* Note: M[i][j] can also come directly from D[i][j] or I[i][j] */
            int32_t m_val = m_best + sub;
            if (d_val < m_val) m_val = d_val;
            if (i_val < m_val) m_val = i_val;

            m_diag = prev_m;
            i_diag = prev_i;
            d_diag = prev_d;

            M[j] = m_val;
            I[j] = i_val;
            D[j] = d_val;
        }
    }

    int32_t ans = M[tlen];
    glorp_free(D);
    glorp_free(I);
    glorp_free(M);
    return ans;
}
