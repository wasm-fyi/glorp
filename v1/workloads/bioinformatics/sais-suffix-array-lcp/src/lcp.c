#include "sais.h"
#include "glorp_shim.h"

void kasai_lcp_and_bwt(const uint8_t *T, const int32_t *SA, int32_t *LCP, uint8_t *BWT, int32_t n) {
    int32_t *isa = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    if (!isa) return;

    for (int32_t i = 0; i < n; i++) {
        int32_t s = SA[i];
        isa[s] = i;
        BWT[i] = T[s == 0 ? (n - 1) : (s - 1)];
    }

    int32_t k = 0;
    LCP[0] = 0;
    for (int32_t i = 0; i < n; i++) {
        int32_t r = isa[i];
        if (r == 0) {
            k = 0;
            continue;
        }
        int32_t j = SA[r - 1];
        while (i + k < n && j + k < n && T[i + k] == T[j + k]) {
            k++;
        }
        LCP[r] = k;
        if (k > 0) k--;
    }

    glorp_free(isa);
}

int verify_sa_lcp(const uint8_t *T, const int32_t *SA, const int32_t *LCP, int32_t n) {
    uint8_t *seen = (uint8_t *)glorp_calloc((size_t)n, 1);
    if (!seen) return -1;

    for (int32_t i = 0; i < n; i++) {
        int32_t p = SA[i];
        if (p < 0 || p >= n || seen[p]) {
            glorp_free(seen);
            return -2;
        }
        seen[p] = 1;
    }
    glorp_free(seen);

    if (LCP[0] != 0) return -3;

    for (int32_t i = 1; i < n; i++) {
        int32_t a = SA[i - 1];
        int32_t b = SA[i];
        int32_t lcp = 0;
        while (a + lcp < n && b + lcp < n && T[a + lcp] == T[b + lcp]) {
            lcp++;
        }
        if (lcp != LCP[i]) return -4;
        if (a + lcp == n) continue;
        if (b + lcp == n || T[a + lcp] > T[b + lcp]) return -5;
    }
    return 0;
}

static inline int dna_sym_idx(uint8_t ch) {
    switch (ch) {
        case 'A': return 1;
        case 'C': return 2;
        case 'G': return 3;
        case 'T': return 4;
        default:  return 0;
    }
}

void fm_index_build(FmIndex *fm, const uint8_t *bwt, int32_t n) {
    fm->n = n;
    fm->bwt = bwt;
    for (int i = 0; i < 256; i++) fm->C[i] = 0;
    for (int32_t i = 0; i < n; i++) fm->C[bwt[i]]++;

    int32_t acc = 0;
    for (int i = 0; i < 256; i++) {
        int32_t cnt = fm->C[i];
        fm->C[i] = acc;
        acc += cnt;
    }

    int32_t n_blocks = (n >> 6) + 1;
    fm->n_blocks = n_blocks;
    fm->occ = (int32_t *)glorp_calloc((size_t)n_blocks * 5u, sizeof(int32_t));
    if (!fm->occ) return;

    int32_t cur[5] = {0, 0, 0, 0, 0};
    for (int32_t i = 0; i < n; i++) {
        if ((i & 63) == 0) {
            int32_t blk = i >> 6;
            for (int s = 0; s < 5; s++) {
                fm->occ[blk * 5 + s] = cur[s];
            }
        }
        cur[dna_sym_idx(bwt[i])]++;
    }
    if ((n & 63) == 0) {
        int32_t blk = n >> 6;
        for (int s = 0; s < 5; s++) {
            fm->occ[blk * 5 + s] = cur[s];
        }
    }
}

static int32_t fm_rank(const FmIndex *fm, uint8_t ch, int32_t pos) {
    if (pos <= 0) return 0;
    int32_t idx = dna_sym_idx(ch);
    int32_t blk = pos >> 6;
    int32_t base = blk << 6;
    int32_t cnt = fm->occ[blk * 5 + idx];
    for (int32_t i = base; i < pos; i++) {
        if (fm->bwt[i] == ch) cnt++;
    }
    return cnt;
}

void fm_index_search(const FmIndex *fm, const uint8_t *pat, int32_t len, int32_t *out_l, int32_t *out_r) {
    int32_t l = 0;
    int32_t r = fm->n;
    for (int32_t i = len - 1; i >= 0 && l < r; i--) {
        uint8_t c = pat[i];
        l = fm->C[c] + fm_rank(fm, c, l);
        r = fm->C[c] + fm_rank(fm, c, r);
    }
    *out_l = l;
    *out_r = r;
}
