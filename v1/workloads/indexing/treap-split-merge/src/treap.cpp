#include "treap.hpp"
#include "glorp_shim.h"

namespace treap {

static inline int64_t min64(int64_t a, int64_t b) { return a < b ? a : b; }

void ImplicitTreap::init(int32_t capacity, uint64_t seed) {
    cap_ = capacity;
    used_ = 0;
    free_head_ = -1;
    root_ = -1;
    rng_ = seed;
    nodes_ = static_cast<Node*>(glorp_malloc(static_cast<size_t>(capacity) * sizeof(Node)));
}

void ImplicitTreap::destroy() {
    if (nodes_) {
        glorp_free(nodes_);
        nodes_ = nullptr;
    }
    root_ = -1;
    used_ = 0;
    free_head_ = -1;
}

int32_t ImplicitTreap::alloc_node(int64_t val) {
    int32_t idx = -1;
    if (free_head_ >= 0) {
        idx = free_head_;
        free_head_ = nodes_[idx].left;
    } else if (used_ < cap_) {
        idx = used_++;
    } else {
        return -1;
    }
    uint64_t r = glorp_splitmix64(&rng_);
    nodes_[idx].prio = static_cast<uint32_t>((r >> 32) ^ r);
    nodes_[idx].left = -1;
    nodes_[idx].right = -1;
    nodes_[idx].sz = 1;
    nodes_[idx].val = val;
    nodes_[idx].sum = val;
    nodes_[idx].min_val = val;
    nodes_[idx].lazy_add = 0;
    nodes_[idx].rev = 0;
    return idx;
}

void ImplicitTreap::free_subtree(int32_t t) {
    if (t < 0) return;
    int32_t l = nodes_[t].left;
    int32_t r = nodes_[t].right;
    nodes_[t].left = free_head_;
    free_head_ = t;
    free_subtree(l);
    free_subtree(r);
}

void ImplicitTreap::push(int32_t t) {
    if (t < 0) return;
    Node& nd = nodes_[t];
    if (nd.rev) {
        int32_t tmp = nd.left;
        nd.left = nd.right;
        nd.right = tmp;
        if (nd.left >= 0) nodes_[nd.left].rev ^= 1;
        if (nd.right >= 0) nodes_[nd.right].rev ^= 1;
        nd.rev = 0;
    }
    if (nd.lazy_add != 0) {
        int64_t d = nd.lazy_add;
        if (nd.left >= 0) {
            Node& lc = nodes_[nd.left];
            lc.val += d;
            lc.sum += d * static_cast<int64_t>(lc.sz);
            lc.min_val += d;
            lc.lazy_add += d;
        }
        if (nd.right >= 0) {
            Node& rc = nodes_[nd.right];
            rc.val += d;
            rc.sum += d * static_cast<int64_t>(rc.sz);
            rc.min_val += d;
            rc.lazy_add += d;
        }
        nd.lazy_add = 0;
    }
}

void ImplicitTreap::pull(int32_t t) {
    if (t < 0) return;
    Node& nd = nodes_[t];
    int32_t sz = 1;
    int64_t sum = nd.val;
    int64_t mn = nd.val;
    if (nd.left >= 0) {
        sz += nodes_[nd.left].sz;
        sum += nodes_[nd.left].sum;
        mn = min64(mn, nodes_[nd.left].min_val);
    }
    if (nd.right >= 0) {
        sz += nodes_[nd.right].sz;
        sum += nodes_[nd.right].sum;
        mn = min64(mn, nodes_[nd.right].min_val);
    }
    nd.sz = sz;
    nd.sum = sum;
    nd.min_val = mn;
}

void ImplicitTreap::split(int32_t t, int32_t k, int32_t& l, int32_t& r) {
    if (t < 0) {
        l = -1;
        r = -1;
        return;
    }
    push(t);
    int32_t lsz = (nodes_[t].left >= 0) ? nodes_[nodes_[t].left].sz : 0;
    if (k <= lsz) {
        split(nodes_[t].left, k, l, nodes_[t].left);
        r = t;
    } else {
        split(nodes_[t].right, k - lsz - 1, nodes_[t].right, r);
        l = t;
    }
    pull(t);
}

int32_t ImplicitTreap::merge(int32_t l, int32_t r) {
    if (l < 0) return r;
    if (r < 0) return l;
    push(l);
    push(r);
    if (nodes_[l].prio > nodes_[r].prio) {
        nodes_[l].right = merge(nodes_[l].right, r);
        pull(l);
        return l;
    } else {
        nodes_[r].left = merge(l, nodes_[r].left);
        pull(r);
        return r;
    }
}

int32_t ImplicitTreap::size() const {
    return (root_ >= 0) ? nodes_[root_].sz : 0;
}

void ImplicitTreap::insert_at(int32_t pos, int64_t val) {
    int32_t n = size();
    if (pos < 0) pos = 0;
    if (pos > n) pos = n;
    int32_t nd = alloc_node(val);
    if (nd < 0) return;
    int32_t l, r;
    split(root_, pos, l, r);
    root_ = merge(merge(l, nd), r);
}

void ImplicitTreap::erase_range(int32_t l_idx, int32_t r_idx) {
    int32_t n = size();
    if (l_idx < 0) l_idx = 0;
    if (r_idx > n) r_idx = n;
    if (l_idx >= r_idx) return;
    int32_t a, b, c;
    split(root_, r_idx, a, c);
    split(a, l_idx, a, b);
    free_subtree(b);
    root_ = merge(a, c);
}

void ImplicitTreap::range_reverse(int32_t l_idx, int32_t r_idx) {
    int32_t n = size();
    if (l_idx < 0) l_idx = 0;
    if (r_idx > n) r_idx = n;
    if (l_idx + 1 >= r_idx) return;
    int32_t a, b, c;
    split(root_, r_idx, a, c);
    split(a, l_idx, a, b);
    if (b >= 0) nodes_[b].rev ^= 1;
    root_ = merge(merge(a, b), c);
}

void ImplicitTreap::range_add(int32_t l_idx, int32_t r_idx, int64_t delta) {
    int32_t n = size();
    if (l_idx < 0) l_idx = 0;
    if (r_idx > n) r_idx = n;
    if (l_idx >= r_idx) return;
    int32_t a, b, c;
    split(root_, r_idx, a, c);
    split(a, l_idx, a, b);
    if (b >= 0) {
        Node& nd = nodes_[b];
        nd.val += delta;
        nd.sum += delta * static_cast<int64_t>(nd.sz);
        nd.min_val += delta;
        nd.lazy_add += delta;
    }
    root_ = merge(merge(a, b), c);
}

void ImplicitTreap::cyclic_shift(int32_t l_idx, int32_t r_idx, int32_t shift) {
    int32_t n = size();
    if (l_idx < 0) l_idx = 0;
    if (r_idx > n) r_idx = n;
    int32_t len = r_idx - l_idx;
    if (len <= 1) return;
    shift %= len;
    if (shift < 0) shift += len;
    if (shift == 0) return;

    int32_t a, b, c;
    split(root_, r_idx, a, c);
    split(a, l_idx, a, b);

    int32_t b1, b2;
    split(b, len - shift, b1, b2);
    b = merge(b2, b1);
    root_ = merge(merge(a, b), c);
}

int64_t ImplicitTreap::range_sum(int32_t l_idx, int32_t r_idx) {
    int32_t n = size();
    if (l_idx < 0) l_idx = 0;
    if (r_idx > n) r_idx = n;
    if (l_idx >= r_idx) return 0;
    int32_t a, b, c;
    split(root_, r_idx, a, c);
    split(a, l_idx, a, b);
    int64_t ans = (b >= 0) ? nodes_[b].sum : 0;
    root_ = merge(merge(a, b), c);
    return ans;
}

int64_t ImplicitTreap::range_min(int32_t l_idx, int32_t r_idx) {
    int32_t n = size();
    if (l_idx < 0) l_idx = 0;
    if (r_idx > n) r_idx = n;
    if (l_idx >= r_idx) return 0;
    int32_t a, b, c;
    split(root_, r_idx, a, c);
    split(a, l_idx, a, b);
    int64_t ans = (b >= 0) ? nodes_[b].min_val : 0;
    root_ = merge(merge(a, b), c);
    return ans;
}

int64_t ImplicitTreap::get_at(int32_t pos) {
    int32_t t = root_;
    while (t >= 0) {
        push(t);
        int32_t lsz = (nodes_[t].left >= 0) ? nodes_[nodes_[t].left].sz : 0;
        if (pos < lsz) {
            t = nodes_[t].left;
        } else if (pos == lsz) {
            return nodes_[t].val;
        } else {
            pos -= lsz + 1;
            t = nodes_[t].right;
        }
    }
    return 0;
}

uint64_t ImplicitTreap::hash_rec(int32_t t, uint64_t h) {
    if (t < 0) return h;
    push(t);
    h = hash_rec(nodes_[t].left, h);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(nodes_[t].val));
    h = hash_rec(nodes_[t].right, h);
    return h;
}

uint64_t ImplicitTreap::hash_inorder() {
    return hash_rec(root_, glorp_fnv1a64_init());
}

} // namespace treap
