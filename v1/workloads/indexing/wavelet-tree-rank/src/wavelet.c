#include "wavelet.h"
#include "glorp_shim.h"

static int32_t build_node(
    WaveletTree *wt,
    uint32_t *seq,
    uint32_t *scratch,
    uint32_t n,
    uint32_t lo,
    uint32_t hi,
    int32_t parent,
    uint8_t is_right
) {
    if (n == 0) return -1;
    int32_t id = (int32_t)(wt->num_nodes++);
    WTNode *nd = &wt->nodes[id];
    nd->lo = lo;
    nd->hi = hi;
    nd->mid = lo + ((hi - lo) >> 1);
    nd->len = n;
    nd->left = -1;
    nd->right = -1;
    nd->parent = parent;
    nd->is_right = is_right;
    nd->bv.words = NULL;
    nd->bv.checkpoints = NULL;
    nd->bv.num_bits = 0;

    if (lo == hi) {
        wt->leaf_of[lo] = id;
        return id;
    }

    bv_init(&nd->bv, n);
    uint32_t mid = nd->mid;
    uint32_t left_cnt = 0;
    for (uint32_t i = 0; i < n; i++) {
        if (seq[i] > mid) {
            bv_set_bit(&nd->bv, i);
        } else {
            left_cnt++;
        }
    }
    bv_build_index(&nd->bv);

    uint32_t li = 0;
    uint32_t ri = left_cnt;
    for (uint32_t i = 0; i < n; i++) {
        if (seq[i] <= mid) scratch[li++] = seq[i];
        else scratch[ri++] = seq[i];
    }
    for (uint32_t i = 0; i < n; i++) {
        seq[i] = scratch[i];
    }

    uint32_t right_cnt = n - left_cnt;
    if (left_cnt > 0) {
        nd->left = build_node(wt, seq, scratch, left_cnt, lo, mid, id, 0);
    }
    if (right_cnt > 0) {
        nd->right = build_node(wt, seq + left_cnt, scratch + left_cnt, right_cnt, mid + 1U, hi, id, 1);
    }
    return id;
}

void wt_build(WaveletTree *wt, const uint32_t *data, uint32_t n, uint32_t sigma) {
    wt->sigma = sigma;
    wt->n = n;
    wt->num_nodes = 0;
    wt->max_nodes = 2U * sigma + 4U;
    wt->nodes = (WTNode *)glorp_calloc(wt->max_nodes, sizeof(WTNode));
    wt->leaf_of = (int32_t *)glorp_malloc(sigma * sizeof(int32_t));
    for (uint32_t s = 0; s < sigma; s++) wt->leaf_of[s] = -1;

    uint32_t *seq = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint32_t *scratch = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    for (uint32_t i = 0; i < n; i++) seq[i] = data[i];

    wt->root = build_node(wt, seq, scratch, n, 0, sigma - 1U, -1, 0);

    glorp_free(scratch);
    glorp_free(seq);
}

void wt_free(WaveletTree *wt) {
    if (wt->nodes) {
        for (uint32_t i = 0; i < wt->num_nodes; i++) {
            bv_free(&wt->nodes[i].bv);
        }
        glorp_free(wt->nodes);
        wt->nodes = NULL;
    }
    if (wt->leaf_of) {
        glorp_free(wt->leaf_of);
        wt->leaf_of = NULL;
    }
}

uint32_t wt_access(const WaveletTree *wt, uint32_t idx) {
    int32_t cur = wt->root;
    uint32_t pos = idx;
    while (cur >= 0) {
        const WTNode *nd = &wt->nodes[cur];
        if (nd->lo == nd->hi) return nd->lo;
        uint32_t bit = bv_get_bit(&nd->bv, pos);
        if (bit == 0) {
            pos = bv_rank0(&nd->bv, pos);
            cur = nd->left;
        } else {
            pos = bv_rank1(&nd->bv, pos);
            cur = nd->right;
        }
    }
    return 0;
}

uint32_t wt_rank(const WaveletTree *wt, uint32_t sym, uint32_t pos) {
    if (sym >= wt->sigma || pos == 0) return 0;
    if (pos > wt->n) pos = wt->n;
    int32_t cur = wt->root;
    while (cur >= 0 && pos > 0) {
        const WTNode *nd = &wt->nodes[cur];
        if (nd->lo == nd->hi) return pos;
        if (sym <= nd->mid) {
            pos = bv_rank0(&nd->bv, pos);
            cur = nd->left;
        } else {
            pos = bv_rank1(&nd->bv, pos);
            cur = nd->right;
        }
    }
    return 0;
}

uint32_t wt_select(const WaveletTree *wt, uint32_t sym, uint32_t k) {
    if (sym >= wt->sigma) return wt->n;
    int32_t cur = wt->leaf_of[sym];
    if (cur < 0 || k >= wt->nodes[cur].len) return wt->n;

    uint32_t pos = k;
    while (wt->nodes[cur].parent >= 0) {
        int32_t par = wt->nodes[cur].parent;
        uint8_t is_r = wt->nodes[cur].is_right;
        const WTNode *pnd = &wt->nodes[par];
        pos = is_r ? bv_select1(&pnd->bv, pos) : bv_select0(&pnd->bv, pos);
        cur = par;
    }
    return pos;
}

uint32_t wt_quantile(const WaveletTree *wt, uint32_t l, uint32_t r, uint32_t k) {
    int32_t cur = wt->root;
    while (cur >= 0) {
        const WTNode *nd = &wt->nodes[cur];
        if (nd->lo == nd->hi) return nd->lo;
        uint32_t l0 = bv_rank0(&nd->bv, l);
        uint32_t r0 = bv_rank0(&nd->bv, r);
        uint32_t zeros_in_range = r0 - l0;
        if (k < zeros_in_range) {
            l = l0;
            r = r0;
            cur = nd->left;
        } else {
            k -= zeros_in_range;
            l = l - l0;
            r = r - r0;
            cur = nd->right;
        }
    }
    return 0;
}

static uint32_t range_count_rec(
    const WaveletTree *wt,
    int32_t cur,
    uint32_t l,
    uint32_t r,
    uint32_t x,
    uint32_t y
) {
    if (cur < 0 || l >= r) return 0;
    const WTNode *nd = &wt->nodes[cur];
    if (nd->hi < x || nd->lo > y) return 0;
    if (x <= nd->lo && nd->hi <= y) return r - l;

    uint32_t l0 = bv_rank0(&nd->bv, l);
    uint32_t r0 = bv_rank0(&nd->bv, r);
    uint32_t ans = 0;
    if (x <= nd->mid) {
        ans += range_count_rec(wt, nd->left, l0, r0, x, y);
    }
    if (y > nd->mid) {
        ans += range_count_rec(wt, nd->right, l - l0, r - r0, x, y);
    }
    return ans;
}

uint32_t wt_range_count(const WaveletTree *wt, uint32_t l, uint32_t r, uint32_t x, uint32_t y) {
    if (l >= r || x > y || y >= wt->sigma) {
        if (x > y || l >= r || x >= wt->sigma) return 0;
        if (y >= wt->sigma) y = wt->sigma - 1U;
    }
    return range_count_rec(wt, wt->root, l, r, x, y);
}
