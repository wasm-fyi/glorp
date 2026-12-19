#include "bkd_tree.h"
#include "glorp_shim.h"

#include <string.h>
#include <wasm_simd128.h>

static inline uint64_t hash_u64(uint64_t x) {
    x ^= x >> 33;
    x *= 0xff51afd7ed558ccdULL;
    x ^= x >> 33;
    x *= 0xc4ceb9fe1a85ec53ULL;
    x ^= x >> 33;
    return x;
}

static int tomb_contains(const BkdForest *f, uint64_t id) {
    if (f->tomb_count == 0) return 0;
    size_t mask = BKD_TOMB_CAP - 1u;
    size_t pos = (size_t)hash_u64(id) & mask;
    for (;;) {
        uint8_t st = f->tomb_state[pos];
        if (st == 0) return 0;
        if (st == 1 && f->tomb_keys[pos] == id) return 1;
        pos = (pos + 1u) & mask;
    }
}

static int tomb_insert(BkdForest *f, uint64_t id) {
    size_t mask = BKD_TOMB_CAP - 1u;
    size_t pos = (size_t)hash_u64(id) & mask;
    size_t first_del = BKD_TOMB_CAP;
    for (;;) {
        uint8_t st = f->tomb_state[pos];
        if (st == 0) {
            size_t dst = (first_del < BKD_TOMB_CAP) ? first_del : pos;
            f->tomb_keys[dst] = id;
            f->tomb_state[dst] = 1;
            f->tomb_count++;
            return 1;
        }
        if (st == 1 && f->tomb_keys[pos] == id) {
            return 0;
        }
        if (st == 2 && first_del == BKD_TOMB_CAP) {
            first_del = pos;
        }
        pos = (pos + 1u) & mask;
    }
}

static void tomb_clear_all(BkdForest *f) {
    if (f->tomb_count == 0) return;
    memset(f->tomb_state, 0, sizeof(f->tomb_state));
    f->tomb_count = 0;
}

static inline float point_dist_sq_simd(const float a[4], const float b[4]) {
    v128_t va = wasm_v128_load(a);
    v128_t vb = wasm_v128_load(b);
    v128_t d = wasm_f32x4_sub(va, vb);
    v128_t sq = wasm_f32x4_mul(d, d);
    // Horizontal sum via shuffle
    v128_t shuf1 = wasm_i32x4_shuffle(sq, sq, 1, 0, 3, 2);
    v128_t sum1 = wasm_f32x4_add(sq, shuf1);
    v128_t shuf2 = wasm_i32x4_shuffle(sum1, sum1, 2, 3, 0, 1);
    v128_t sum2 = wasm_f32x4_add(sum1, shuf2);
    return wasm_f32x4_extract_lane(sum2, 0);
}

static inline float aabb_min_dist_sq(const float q[4], const float bmin[4], const float bmax[4]) {
    v128_t vq = wasm_v128_load(q);
    v128_t vmin = wasm_v128_load(bmin);
    v128_t vmax = wasm_v128_load(bmax);
    v128_t clamped = wasm_f32x4_relaxed_max(vmin, wasm_f32x4_relaxed_min(vmax, vq));
    v128_t d = wasm_f32x4_sub(vq, clamped);
    v128_t sq = wasm_f32x4_mul(d, d);
    v128_t shuf1 = wasm_i32x4_shuffle(sq, sq, 1, 0, 3, 2);
    v128_t sum1 = wasm_f32x4_add(sq, shuf1);
    v128_t shuf2 = wasm_i32x4_shuffle(sum1, sum1, 2, 3, 0, 1);
    v128_t sum2 = wasm_f32x4_add(sum1, shuf2);
    return wasm_f32x4_extract_lane(sum2, 0);
}

static void swap_points(BkdPoint *a, BkdPoint *b) {
    BkdPoint tmp = *a;
    *a = *b;
    *b = tmp;
}

static void quickselect_points(BkdPoint *pts, size_t l, size_t r, size_t k, int dim) {
    while (l + 1u < r) {
        size_t mid = l + ((r - l) >> 1);
        float a = pts[l].coords[dim];
        float b = pts[mid].coords[dim];
        float c = pts[r - 1u].coords[dim];
        size_t piv_idx = mid;
        if ((a < b && b < c) || (c < b && b < a)) piv_idx = mid;
        else if ((b < a && a < c) || (c < a && a < b)) piv_idx = l;
        else piv_idx = r - 1u;

        swap_points(&pts[piv_idx], &pts[r - 1u]);
        float piv = pts[r - 1u].coords[dim];
        size_t store = l;
        for (size_t i = l; i + 1u < r; i++) {
            if (pts[i].coords[dim] < piv) {
                swap_points(&pts[i], &pts[store]);
                store++;
            }
        }
        swap_points(&pts[store], &pts[r - 1u]);
        if (store == k) return;
        if (k < store) r = store;
        else l = store + 1u;
    }
}

static uint32_t build_kdtree_rec(BkdPoint *pts,
                                 BkdNode *nodes,
                                 size_t *node_cursor,
                                 size_t l,
                                 size_t r) {
    uint32_t idx = (uint32_t)(*node_cursor);
    (*node_cursor)++;
    BkdNode *nd = &nodes[idx];

    v128_t vmin = wasm_v128_load(pts[l].coords);
    v128_t vmax = vmin;
    for (size_t i = l + 1u; i < r; i++) {
        v128_t v = wasm_v128_load(pts[i].coords);
        vmin = wasm_f32x4_relaxed_min(vmin, v);
        vmax = wasm_f32x4_relaxed_max(vmax, v);
    }
    wasm_v128_store(nd->bmin, vmin);
    wasm_v128_store(nd->bmax, vmax);

    if (r - l <= BKD_LEAF_CAP) {
        nd->is_leaf = 1;
        nd->split_dim = 0;
        nd->split_val = 0.0f;
        nd->left_or_start = (uint32_t)l;
        nd->right_or_end = (uint32_t)r;
        return idx;
    }

    int best_dim = 0;
    float best_span = nd->bmax[0] - nd->bmin[0];
    for (int d = 1; d < BKD_DIMS; d++) {
        float sp = nd->bmax[d] - nd->bmin[d];
        if (sp > best_span) {
            best_span = sp;
            best_dim = d;
        }
    }

    size_t mid = l + ((r - l) >> 1);
    quickselect_points(pts, l, r, mid, best_dim);

    nd->is_leaf = 0;
    nd->split_dim = (uint8_t)best_dim;
    nd->split_val = pts[mid].coords[best_dim];
    uint32_t left_idx = build_kdtree_rec(pts, nodes, node_cursor, l, mid);
    uint32_t right_idx = build_kdtree_rec(pts, nodes, node_cursor, mid, r);
    // Re-fetch pointer after recursive vector/node allocations (nodes array is fixed-size, safe)
    nodes[idx].left_or_start = left_idx;
    nodes[idx].right_or_end = right_idx;
    return idx;
}

static void bkd_build_static(BkdStaticTree *t, BkdPoint *pts, size_t n) {
    // Every leaf has > BKD_LEAF_CAP/2 points when split from > BKD_LEAF_CAP, so nodes <= 2*n/9 + 2
    size_t max_nodes = (n / 4u) + 16u;
    if (max_nodes > 2u * n) max_nodes = 2u * n;
    BkdNode *nodes = (BkdNode *)glorp_malloc(max_nodes * sizeof(BkdNode));
    size_t cursor = 0;
    build_kdtree_rec(pts, nodes, &cursor, 0, n);
    t->points = pts;
    t->nodes = nodes;
    t->num_points = n;
    t->num_nodes = cursor;
    t->active = 1;
}

void bkd_init(BkdForest *f) {
    memset(f, 0, sizeof(*f));
}

static void bkd_flush_buffer(BkdForest *f) {
    // Find first empty level j
    size_t j = 0;
    while (j < BKD_MAX_LEVELS && f->levels[j].active) {
        j++;
    }
    if (j == BKD_MAX_LEVELS) {
        j = BKD_MAX_LEVELS - 1u;
    }

    size_t total = 0;
    for (size_t i = 0; i < f->buf_len; i++) {
        if (!tomb_contains(f, f->buf[i].id)) total++;
    }
    for (size_t lvl = 0; lvl < j; lvl++) {
        if (f->levels[lvl].active) {
            const BkdStaticTree *st = &f->levels[lvl];
            for (size_t i = 0; i < st->num_points; i++) {
                if (!tomb_contains(f, st->points[i].id)) total++;
            }
        }
    }

    if (total == 0) {
        f->buf_len = 0;
        for (size_t lvl = 0; lvl < j; lvl++) {
            f->levels[lvl].active = 0;
        }
        f->merge_count++;
        return;
    }

    BkdPoint *merged = (BkdPoint *)glorp_malloc(total * sizeof(BkdPoint));
    size_t w = 0;
    for (size_t i = 0; i < f->buf_len; i++) {
        if (!tomb_contains(f, f->buf[i].id)) {
            merged[w++] = f->buf[i];
        }
    }
    for (size_t lvl = 0; lvl < j; lvl++) {
        if (f->levels[lvl].active) {
            const BkdStaticTree *st = &f->levels[lvl];
            for (size_t i = 0; i < st->num_points; i++) {
                if (!tomb_contains(f, st->points[i].id)) {
                    merged[w++] = st->points[i];
                }
            }
            glorp_free(f->levels[lvl].points);
            glorp_free(f->levels[lvl].nodes);
            f->levels[lvl].active = 0;
            f->levels[lvl].points = NULL;
            f->levels[lvl].nodes = NULL;
            f->levels[lvl].num_points = 0;
            f->levels[lvl].num_nodes = 0;
        }
    }

    f->buf_len = 0;
    // Clear tombstones when a full flush across all levels happens
    if (j == BKD_MAX_LEVELS - 1u) {
        tomb_clear_all(f);
    }

    if (w < BKD_BUF_CAP) {
        memcpy(f->buf, merged, w * sizeof(BkdPoint));
        f->buf_len = w;
        glorp_free(merged);
    } else {
        bkd_build_static(&f->levels[j], merged, w);
    }
    f->merge_count++;
}

void bkd_insert(BkdForest *f, const BkdPoint *pt) {
    if (f->buf_len >= BKD_BUF_CAP) {
        bkd_flush_buffer(f);
    }
    f->buf[f->buf_len++] = *pt;
    f->live_count++;
}

int bkd_delete(BkdForest *f, uint64_t id) {
    if (tomb_insert(f, id)) {
        if (f->live_count > 0) f->live_count--;
        return 1;
    }
    return 0;
}

static inline int point_in_box(const float p[4], v128_t qmin, v128_t qmax) {
    v128_t vp = wasm_v128_load(p);
    v128_t ge = wasm_f32x4_ge(vp, qmin);
    v128_t le = wasm_f32x4_le(vp, qmax);
    return wasm_i32x4_all_true(wasm_v128_and(ge, le));
}

static inline int box_overlaps(const float bmin[4], const float bmax[4], v128_t qmin, v128_t qmax) {
    v128_t vmin = wasm_v128_load(bmin);
    v128_t vmax = wasm_v128_load(bmax);
    v128_t c1 = wasm_f32x4_ge(vmax, qmin);
    v128_t c2 = wasm_f32x4_le(vmin, qmax);
    return wasm_i32x4_all_true(wasm_v128_and(c1, c2));
}

static void range_walk_node(const BkdForest *f,
                            const BkdStaticTree *t,
                            uint32_t node_idx,
                            v128_t qmin,
                            v128_t qmax,
                            uint64_t *out_ids,
                            size_t max_out,
                            size_t *out_len) {
    const BkdNode *nd = &t->nodes[node_idx];
    if (!box_overlaps(nd->bmin, nd->bmax, qmin, qmax)) {
        return;
    }
    if (nd->is_leaf) {
        for (uint32_t i = nd->left_or_start; i < nd->right_or_end; i++) {
            const BkdPoint *pt = &t->points[i];
            if (point_in_box(pt->coords, qmin, qmax) && !tomb_contains(f, pt->id)) {
                if (*out_len < max_out) {
                    out_ids[*out_len] = pt->id;
                }
                (*out_len)++;
            }
        }
        return;
    }
    range_walk_node(f, t, nd->left_or_start, qmin, qmax, out_ids, max_out, out_len);
    __attribute__((musttail)) return range_walk_node(
        f, t, nd->right_or_end, qmin, qmax, out_ids, max_out, out_len);
}

size_t bkd_range_query(const BkdForest *f,
                       const float qmin[BKD_DIMS],
                       const float qmax[BKD_DIMS],
                       uint64_t *out_ids,
                       size_t max_out) {
    v128_t vmin = wasm_v128_load(qmin);
    v128_t vmax = wasm_v128_load(qmax);
    size_t count = 0;

    for (size_t i = 0; i < f->buf_len; i++) {
        if (point_in_box(f->buf[i].coords, vmin, vmax) && !tomb_contains(f, f->buf[i].id)) {
            if (count < max_out) out_ids[count] = f->buf[i].id;
            count++;
        }
    }
    for (size_t lvl = 0; lvl < BKD_MAX_LEVELS; lvl++) {
        if (f->levels[lvl].active) {
            range_walk_node(f, &f->levels[lvl], 0u, vmin, vmax, out_ids, max_out, &count);
        }
    }
    return count;
}

typedef struct {
    float dist_sq;
    uint32_t tree_lvl;
    uint32_t node_idx;
} KnnHeapItem;

static void heap_push(KnnHeapItem *h, size_t *sz, size_t cap, KnnHeapItem item) {
    if (*sz >= cap) return;
    size_t i = (*sz)++;
    while (i > 0) {
        size_t p = (i - 1u) >> 1;
        if (h[p].dist_sq <= item.dist_sq) break;
        h[i] = h[p];
        i = p;
    }
    h[i] = item;
}

static KnnHeapItem heap_pop(KnnHeapItem *h, size_t *sz) {
    KnnHeapItem top = h[0];
    size_t n = --(*sz);
    KnnHeapItem last = h[n];
    size_t i = 0;
    for (;;) {
        size_t l = 2u * i + 1u;
        if (l >= n) break;
        size_t r = l + 1u;
        size_t best = (r < n && h[r].dist_sq < h[l].dist_sq) ? r : l;
        if (last.dist_sq <= h[best].dist_sq) break;
        h[i] = h[best];
        i = best;
    }
    h[i] = last;
    return top;
}

static void insert_knn_best(BkdNeighbor *best, size_t *len, size_t k, uint64_t id, float d2) {
    if (*len < k) {
        size_t i = (*len)++;
        while (i > 0 && best[i - 1u].dist_sq > d2) {
            best[i] = best[i - 1u];
            i--;
        }
        best[i].id = id;
        best[i].dist_sq = d2;
    } else if (d2 < best[k - 1u].dist_sq) {
        size_t i = k - 1u;
        while (i > 0 && best[i - 1u].dist_sq > d2) {
            best[i] = best[i - 1u];
            i--;
        }
        best[i].id = id;
        best[i].dist_sq = d2;
    }
}

size_t bkd_knn_query(const BkdForest *f,
                     const float query[BKD_DIMS],
                     size_t k,
                     BkdNeighbor *out_knn) {
    size_t best_len = 0;

    for (size_t i = 0; i < f->buf_len; i++) {
        if (!tomb_contains(f, f->buf[i].id)) {
            float d2 = point_dist_sq_simd(query, f->buf[i].coords);
            insert_knn_best(out_knn, &best_len, k, f->buf[i].id, d2);
        }
    }

    enum { KNN_HEAP_CAP = 1024 };
    KnnHeapItem pq[KNN_HEAP_CAP];
    size_t pq_sz = 0;

    for (uint32_t lvl = 0; lvl < BKD_MAX_LEVELS; lvl++) {
        if (f->levels[lvl].active) {
            float d2 = aabb_min_dist_sq(query, f->levels[lvl].nodes[0].bmin, f->levels[lvl].nodes[0].bmax);
            heap_push(pq, &pq_sz, KNN_HEAP_CAP, (KnnHeapItem){ d2, lvl, 0u });
        }
    }

    while (pq_sz > 0) {
        KnnHeapItem top = heap_pop(pq, &pq_sz);
        if (best_len == k && top.dist_sq >= out_knn[k - 1u].dist_sq) {
            break;
        }
        const BkdStaticTree *t = &f->levels[top.tree_lvl];
        const BkdNode *nd = &t->nodes[top.node_idx];
        if (nd->is_leaf) {
            for (uint32_t i = nd->left_or_start; i < nd->right_or_end; i++) {
                const BkdPoint *pt = &t->points[i];
                if (!tomb_contains(f, pt->id)) {
                    float d2 = point_dist_sq_simd(query, pt->coords);
                    insert_knn_best(out_knn, &best_len, k, pt->id, d2);
                }
            }
        } else {
            uint32_t li = nd->left_or_start;
            uint32_t ri = nd->right_or_end;
            float dl = aabb_min_dist_sq(query, t->nodes[li].bmin, t->nodes[li].bmax);
            float dr = aabb_min_dist_sq(query, t->nodes[ri].bmin, t->nodes[ri].bmax);
            if (best_len < k || dl < out_knn[k - 1u].dist_sq) {
                heap_push(pq, &pq_sz, KNN_HEAP_CAP, (KnnHeapItem){ dl, top.tree_lvl, li });
            }
            if (best_len < k || dr < out_knn[k - 1u].dist_sq) {
                heap_push(pq, &pq_sz, KNN_HEAP_CAP, (KnnHeapItem){ dr, top.tree_lvl, ri });
            }
        }
    }
    return best_len;
}
