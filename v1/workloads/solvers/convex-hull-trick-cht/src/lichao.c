#include "cht.h"

static inline bool better_val(int64_t a, int64_t b, bool is_max) {
    return is_max ? (a > b) : (a < b);
}

static inline int32_t alloc_node(LiChaoTree* t, Line ln, bool has_line, int32_t left, int32_t right) {
    if (t->count >= t->cap) __builtin_trap();
    int32_t id = (int32_t)t->count++;
    t->nodes[id].ln = ln;
    t->nodes[id].has_line = has_line;
    t->nodes[id].left = left;
    t->nodes[id].right = right;
    return id;
}

static inline int32_t clone_node(LiChaoTree* t, int32_t src) {
    if (src < 0) {
        return alloc_node(t, (Line){0, 0}, false, -1, -1);
    }
    LiChaoNode nd = t->nodes[src];
    return alloc_node(t, nd.ln, nd.has_line, nd.left, nd.right);
}

void lichao_init(LiChaoTree* t, uint32_t max_nodes, int64_t x_min, int64_t x_max, bool is_max) {
    t->nodes = (LiChaoNode*)glorp_malloc((size_t)max_nodes * sizeof(LiChaoNode));
    t->count = 0;
    t->cap = max_nodes;
    t->x_min = x_min;
    t->x_max = x_max;
    t->is_max = is_max;
}

static int32_t insert_rec(LiChaoTree* t, int32_t node, int64_t l, int64_t r, Line nw, bool persist) {
    if (node < 0) {
        return alloc_node(t, nw, true, -1, -1);
    }
    if (persist) {
        node = clone_node(t, node);
    }
    if (!t->nodes[node].has_line) {
        t->nodes[node].ln = nw;
        t->nodes[node].has_line = true;
        return node;
    }

    int64_t mid = l + ((r - l) >> 1);
    Line cur = t->nodes[node].ln;
    bool left_better = better_val(eval_line(nw, l), eval_line(cur, l), t->is_max);
    bool mid_better  = better_val(eval_line(nw, mid), eval_line(cur, mid), t->is_max);

    if (mid_better) {
        t->nodes[node].ln = nw;
        nw = cur;
    }
    if (l == r) return node;

    if (left_better != mid_better) {
        int32_t nl = insert_rec(t, t->nodes[node].left, l, mid, nw, persist);
        t->nodes[node].left = nl;
    } else {
        int32_t nr = insert_rec(t, t->nodes[node].right, mid + 1, r, nw, persist);
        t->nodes[node].right = nr;
    }
    return node;
}

int32_t lichao_insert_mut(LiChaoTree* t, int32_t root, Line ln) {
    return insert_rec(t, root, t->x_min, t->x_max, ln, false);
}

int32_t lichao_insert_persistent(LiChaoTree* t, int32_t root, Line ln) {
    return insert_rec(t, root, t->x_min, t->x_max, ln, true);
}

static int32_t insert_seg_rec(LiChaoTree* t, int32_t node, int64_t l, int64_t r, int64_t ql, int64_t qr, Line ln) {
    if (qr < l || r < ql) return node;
    if (ql <= l && r <= qr) {
        return insert_rec(t, node, l, r, ln, false);
    }
    if (node < 0) {
        node = alloc_node(t, (Line){0, 0}, false, -1, -1);
    }
    int64_t mid = l + ((r - l) >> 1);
    int32_t nl = insert_seg_rec(t, t->nodes[node].left, l, mid, ql, qr, ln);
    int32_t nr = insert_seg_rec(t, t->nodes[node].right, mid + 1, r, ql, qr, ln);
    t->nodes[node].left = nl;
    t->nodes[node].right = nr;
    return node;
}

int32_t lichao_insert_segment_mut(LiChaoTree* t, int32_t root, int64_t ql, int64_t qr, Line ln) {
    if (ql > qr) return root;
    if (ql < t->x_min) ql = t->x_min;
    if (qr > t->x_max) qr = t->x_max;
    return insert_seg_rec(t, root, t->x_min, t->x_max, ql, qr, ln);
}

int64_t lichao_query(const LiChaoTree* t, int32_t root, int64_t x) {
    int64_t best = t->is_max ? -CHT_INF : CHT_INF;
    int32_t node = root;
    int64_t l = t->x_min, r = t->x_max;

    while (node >= 0) {
        if (t->nodes[node].has_line) {
            int64_t v = eval_line(t->nodes[node].ln, x);
            if (better_val(v, best, t->is_max)) best = v;
        }
        if (l == r) break;
        int64_t mid = l + ((r - l) >> 1);
        if (x <= mid) {
            node = t->nodes[node].left;
            r = mid;
        } else {
            node = t->nodes[node].right;
            l = mid + 1;
        }
    }
    return best;
}
