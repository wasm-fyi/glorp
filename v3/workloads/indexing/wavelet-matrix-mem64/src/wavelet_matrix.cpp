#include "wavelet_matrix.hpp"
#include "glorp_shim.h"

void WaveletMatrix64::build(const uint32_t *data, size_t len, uint32_t bit_width) {
    n = len;
    bits = bit_width;
    levels = (BitVector64 *)glorp_calloc(bits, sizeof(BitVector64));
    zeros = (size_t *)glorp_calloc(bits, sizeof(size_t));

    uint32_t *cur = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    uint32_t *nxt = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    for (size_t i = 0; i < n; i++) cur[i] = data[i];

    for (uint32_t l = 0; l < bits; l++) {
        uint32_t shift = bits - 1u - l;
        levels[l].init(n);

        size_t zc = 0;
        for (size_t i = 0; i < n; i++) {
            if (((cur[i] >> shift) & 1u) == 0u) {
                zc++;
            } else {
                levels[l].set_bit(i);
            }
        }
        levels[l].build_rank();
        zeros[l] = zc;

        size_t p0 = 0;
        size_t p1 = zc;
        for (size_t i = 0; i < n; i++) {
            uint32_t v = cur[i];
            if (((v >> shift) & 1u) == 0u) {
                nxt[p0++] = v;
            } else {
                nxt[p1++] = v;
            }
        }
        uint32_t *tmp = cur;
        cur = nxt;
        nxt = tmp;
    }

    glorp_free(cur);
    glorp_free(nxt);
}

uint32_t WaveletMatrix64::access(size_t i) const {
    uint32_t val = 0;
    for (uint32_t l = 0; l < bits; l++) {
        uint32_t shift = bits - 1u - l;
        if (levels[l].access(i)) {
            val |= (1u << shift);
            i = zeros[l] + levels[l].rank1(i);
        } else {
            i = levels[l].rank0(i);
        }
    }
    return val;
}

size_t WaveletMatrix64::rank(uint32_t sym, size_t pos) const {
    if (pos == 0) return 0;
    if (pos > n) pos = n;
    size_t l_idx = 0;
    size_t r_idx = pos;
    for (uint32_t l = 0; l < bits; l++) {
        uint32_t shift = bits - 1u - l;
        if ((sym >> shift) & 1u) {
            l_idx = zeros[l] + levels[l].rank1(l_idx);
            r_idx = zeros[l] + levels[l].rank1(r_idx);
        } else {
            l_idx = levels[l].rank0(l_idx);
            r_idx = levels[l].rank0(r_idx);
        }
        if (l_idx >= r_idx) return 0;
    }
    return r_idx - l_idx;
}

size_t WaveletMatrix64::select(uint32_t sym, size_t k) const {
    // Track [l_idx, r_idx) downward to leaf level, then climb upward via select0/select1
    size_t l_idx = 0;
    size_t r_idx = n;
    for (uint32_t l = 0; l < bits; l++) {
        uint32_t shift = bits - 1u - l;
        if ((sym >> shift) & 1u) {
            l_idx = zeros[l] + levels[l].rank1(l_idx);
            r_idx = zeros[l] + levels[l].rank1(r_idx);
        } else {
            l_idx = levels[l].rank0(l_idx);
            r_idx = levels[l].rank0(r_idx);
        }
        if (l_idx >= r_idx) return n;
    }
    if (k >= (r_idx - l_idx)) return n;

    size_t pos = l_idx + k;
    for (int l = (int)bits - 1; l >= 0; l--) {
        uint32_t shift = bits - 1u - (uint32_t)l;
        if ((sym >> shift) & 1u) {
            pos = levels[l].select1(pos - zeros[l]);
        } else {
            pos = levels[l].select0(pos);
        }
    }
    return pos;
}

uint32_t WaveletMatrix64::quantile(size_t l_idx, size_t r_idx, size_t k) const {
    uint32_t val = 0;
    for (uint32_t l = 0; l < bits; l++) {
        uint32_t shift = bits - 1u - l;
        size_t r0_l = levels[l].rank0(l_idx);
        size_t r0_r = levels[l].rank0(r_idx);
        size_t z_in_range = r0_r - r0_l;
        if (k < z_in_range) {
            l_idx = r0_l;
            r_idx = r0_r;
        } else {
            k -= z_in_range;
            val |= (1u << shift);
            l_idx = zeros[l] + (l_idx - r0_l);
            r_idx = zeros[l] + (r_idx - r0_r);
        }
    }
    return val;
}

static size_t range_count_less_rec(const WaveletMatrix64 &wm, uint32_t lvl,
                                   size_t l_idx, size_t r_idx, uint32_t upper) {
    if (l_idx >= r_idx || upper == 0) return 0;
    if (lvl == wm.bits) return 0;
    uint32_t shift = wm.bits - 1u - lvl;
    size_t r0_l = wm.levels[lvl].rank0(l_idx);
    size_t r0_r = wm.levels[lvl].rank0(r_idx);
    size_t z_cnt = r0_r - r0_l;
    if ((upper >> shift) & 1u) {
        size_t l1 = wm.zeros[lvl] + (l_idx - r0_l);
        size_t r1 = wm.zeros[lvl] + (r_idx - r0_r);
        return z_cnt + range_count_less_rec(wm, lvl + 1u, l1, r1, upper);
    } else {
        return range_count_less_rec(wm, lvl + 1u, r0_l, r0_r, upper);
    }
}

size_t WaveletMatrix64::range_count(size_t l, size_t r, uint32_t lo_val, uint32_t hi_val) const {
    if (l >= r || lo_val >= hi_val) return 0;
    size_t c_hi = (hi_val >= (1u << bits)) ? (r - l) : range_count_less_rec(*this, 0, l, r, hi_val);
    size_t c_lo = (lo_val == 0) ? 0 : range_count_less_rec(*this, 0, l, r, lo_val);
    return c_hi - c_lo;
}

struct HeapNode {
    size_t count;
    size_t l_idx;
    size_t r_idx;
    uint32_t level;
    uint32_t sym;
};

static void heap_push(HeapNode *heap, uint32_t &sz, const HeapNode &node) {
    uint32_t i = sz++;
    heap[i] = node;
    while (i > 0) {
        uint32_t p = (i - 1u) >> 1;
        if (heap[p].count > heap[i].count ||
            (heap[p].count == heap[i].count && heap[p].sym <= heap[i].sym)) {
            break;
        }
        HeapNode tmp = heap[p];
        heap[p] = heap[i];
        heap[i] = tmp;
        i = p;
    }
}

static HeapNode heap_pop(HeapNode *heap, uint32_t &sz) {
    HeapNode top = heap[0];
    heap[0] = heap[--sz];
    uint32_t i = 0;
    while (true) {
        uint32_t l = (i << 1) + 1u;
        uint32_t r = l + 1u;
        uint32_t best = i;
        if (l < sz && (heap[l].count > heap[best].count ||
            (heap[l].count == heap[best].count && heap[l].sym < heap[best].sym))) {
            best = l;
        }
        if (r < sz && (heap[r].count > heap[best].count ||
            (heap[r].count == heap[best].count && heap[r].sym < heap[best].sym))) {
            best = r;
        }
        if (best == i) break;
        HeapNode tmp = heap[i];
        heap[i] = heap[best];
        heap[best] = tmp;
        i = best;
    }
    return top;
}

uint32_t WaveletMatrix64::top_k(size_t l, size_t r, uint32_t k, FreqItem *out) const {
    if (l >= r || k == 0) return 0;
    uint32_t cap = 4096u;
    HeapNode *heap = (HeapNode *)glorp_malloc(cap * sizeof(HeapNode));
    uint32_t hsz = 0;
    heap_push(heap, hsz, {r - l, l, r, 0, 0});

    uint32_t found = 0;
    while (hsz > 0 && found < k) {
        HeapNode cur = heap_pop(heap, hsz);
        if (cur.level == bits) {
            out[found++] = {cur.sym, (uint32_t)cur.count};
            continue;
        }
        uint32_t shift = bits - 1u - cur.level;
        size_t r0_l = levels[cur.level].rank0(cur.l_idx);
        size_t r0_r = levels[cur.level].rank0(cur.r_idx);
        size_t c0 = r0_r - r0_l;
        size_t c1 = cur.count - c0;
        if (c0 > 0 && hsz + 2u < cap) {
            heap_push(heap, hsz, {c0, r0_l, r0_r, cur.level + 1u, cur.sym});
        }
        if (c1 > 0 && hsz + 2u < cap) {
            size_t l1 = zeros[cur.level] + (cur.l_idx - r0_l);
            size_t r1 = zeros[cur.level] + (cur.r_idx - r0_r);
            heap_push(heap, hsz, {c1, l1, r1, cur.level + 1u, cur.sym | (1u << shift)});
        }
    }
    glorp_free(heap);
    return found;
}

static void intersect_rec(const WaveletMatrix64 &wm, uint32_t lvl,
                          size_t l1, size_t r1, size_t l2, size_t r2,
                          uint32_t sym, uint32_t *out, uint32_t &cnt, uint32_t max_out) {
    if (l1 >= r1 || l2 >= r2 || cnt >= max_out) return;
    if (lvl == wm.bits) {
        out[cnt++] = sym;
        return;
    }
    uint32_t shift = wm.bits - 1u - lvl;
    size_t z1_l = wm.levels[lvl].rank0(l1), z1_r = wm.levels[lvl].rank0(r1);
    size_t z2_l = wm.levels[lvl].rank0(l2), z2_r = wm.levels[lvl].rank0(r2);
    if (z1_l < z1_r && z2_l < z2_r) {
        intersect_rec(wm, lvl + 1u, z1_l, z1_r, z2_l, z2_r, sym, out, cnt, max_out);
    }
    size_t o1_l = wm.zeros[lvl] + (l1 - z1_l), o1_r = wm.zeros[lvl] + (r1 - z1_r);
    size_t o2_l = wm.zeros[lvl] + (l2 - z2_l), o2_r = wm.zeros[lvl] + (r2 - z2_r);
    if (o1_l < o1_r && o2_l < o2_r) {
        intersect_rec(wm, lvl + 1u, o1_l, o1_r, o2_l, o2_r, sym | (1u << shift), out, cnt, max_out);
    }
}

uint32_t WaveletMatrix64::range_intersect(size_t l1, size_t r1, size_t l2, size_t r2,
                                          uint32_t *out_syms, uint32_t max_out) const {
    uint32_t cnt = 0;
    intersect_rec(*this, 0, l1, r1, l2, r2, 0, out_syms, cnt, max_out);
    return cnt;
}
