#include "tsp_art.h"

static inline float coord_of(const StippleSet *ss, uint32_t idx, uint8_t axis) {
    return (axis == 0u) ? ss->px[idx] : ss->py[idx];
}

static void quickselect_indices(
    const StippleSet *ss,
    uint32_t *idx,
    int32_t left,
    int32_t right,
    int32_t target,
    uint8_t axis
) {
    while (left < right) {
        int32_t mid = left + ((right - left) >> 1);
        float pivot = coord_of(ss, idx[mid], axis);
        uint32_t tmp = idx[mid];
        idx[mid] = idx[right];
        idx[right] = tmp;

        int32_t store = left;
        for (int32_t i = left; i < right; i++) {
            float v = coord_of(ss, idx[i], axis);
            if (v < pivot || (v == pivot && idx[i] < tmp)) {
                uint32_t t = idx[store];
                idx[store] = idx[i];
                idx[i] = t;
                store++;
            }
        }
        idx[right] = idx[store];
        idx[store] = tmp;

        if (store == target) {
            return;
        } else if (store < target) {
            left = store + 1;
        } else {
            right = store - 1;
        }
    }
}

static int32_t build_recursive(
    KDTree *tree,
    const StippleSet *ss,
    uint32_t *indices,
    int32_t l,
    int32_t r,
    int32_t parent,
    uint32_t *next_node
) {
    if (l > r) return -1;

    float min_x = ss->px[indices[l]];
    float max_x = min_x;
    float min_y = ss->py[indices[l]];
    float max_y = min_y;
    for (int32_t i = l + 1; i <= r; i++) {
        float x = ss->px[indices[i]];
        float y = ss->py[indices[i]];
        if (x < min_x) min_x = x;
        if (x > max_x) max_x = x;
        if (y < min_y) min_y = y;
        if (y > max_y) max_y = y;
    }

    uint8_t axis = ((max_x - min_x) >= (max_y - min_y)) ? 0u : 1u;
    int32_t mid = l + ((r - l) >> 1);
    quickselect_indices(ss, indices, l, r, mid, axis);

    int32_t node_id = (int32_t)(*next_node)++;
    uint32_t pid = indices[mid];

    KDNode *node = &tree->nodes[node_id];
    node->point_idx = pid;
    node->parent = parent;
    node->axis = axis;
    node->split_val = coord_of(ss, pid, axis);
    node->min_x = min_x;
    node->max_x = max_x;
    node->min_y = min_y;
    node->max_y = max_y;
    node->unvisited_count = (uint32_t)(r - l + 1);
    tree->point_to_node[pid] = (uint32_t)node_id;

    node->left  = build_recursive(tree, ss, indices, l, mid - 1, node_id, next_node);
    node->right = build_recursive(tree, ss, indices, mid + 1, r, node_id, next_node);
    return node_id;
}

void kdtree_build(KDTree *tree, const StippleSet *ss) {
    uint32_t n = ss->count;
    tree->count = n;
    tree->nodes = (KDNode *)glorp_malloc((size_t)n * sizeof(KDNode));
    tree->point_to_node = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));

    uint32_t *indices = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));
    for (uint32_t i = 0u; i < n; i++) {
        indices[i] = i;
    }

    uint32_t next_node = 0u;
    tree->root = build_recursive(tree, ss, indices, 0, (int32_t)n - 1, -1, &next_node);
    glorp_free(indices);
}

static inline float kd_bbox_dist2(const KDNode *n, float qx, float qy) {
    float dx = 0.0f;
    if (qx < n->min_x) dx = n->min_x - qx;
    else if (qx > n->max_x) dx = qx - n->max_x;

    float dy = 0.0f;
    if (qy < n->min_y) dy = n->min_y - qy;
    else if (qy > n->max_y) dy = qy - n->max_y;

    return dx * dx + dy * dy;
}

typedef struct {
    const uint8_t *visited;
    float qx;
    float qy;
    float best_d2;
    uint32_t best_idx;
    int32_t sp;
    int32_t stack[64];
} KDNNState;

static void kd_nn_step(const KDTree *tree, const StippleSet *ss, KDNNState *st) {
    if (st->sp <= 0) return;

    int32_t ni = st->stack[--st->sp];
    if (ni < 0) {
        __attribute__((musttail)) return kd_nn_step(tree, ss, st);
    }

    const KDNode *n = &tree->nodes[ni];
    if (n->unvisited_count == 0u) {
        __attribute__((musttail)) return kd_nn_step(tree, ss, st);
    }

    float bbd2 = kd_bbox_dist2(n, st->qx, st->qy);
    if (bbd2 > st->best_d2) {
        __attribute__((musttail)) return kd_nn_step(tree, ss, st);
    }

    uint32_t pid = n->point_idx;
    if (!st->visited[pid]) {
        float dx = ss->px[pid] - st->qx;
        float dy = ss->py[pid] - st->qy;
        float d2 = dx * dx + dy * dy;
        if (d2 < st->best_d2 || (d2 == st->best_d2 && pid < st->best_idx)) {
            st->best_d2 = d2;
            st->best_idx = pid;
        }
    }

    float diff = (n->axis == 0u) ? (st->qx - n->split_val) : (st->qy - n->split_val);
    int32_t near_c = (diff <= 0.0f) ? n->left : n->right;
    int32_t far_c  = (diff <= 0.0f) ? n->right : n->left;

    if (far_c >= 0 && tree->nodes[far_c].unvisited_count > 0u && st->sp < 63) {
        st->stack[st->sp++] = far_c;
    }
    if (near_c >= 0 && tree->nodes[near_c].unvisited_count > 0u && st->sp < 63) {
        st->stack[st->sp++] = near_c;
    }

    __attribute__((musttail)) return kd_nn_step(tree, ss, st);
}

static void kd_mark_visited(KDTree *tree, uint8_t *visited, uint32_t pid) {
    visited[pid] = 1u;
    int32_t ni = (int32_t)tree->point_to_node[pid];
    while (ni >= 0) {
        if (tree->nodes[ni].unvisited_count > 0u) {
            tree->nodes[ni].unvisited_count--;
        }
        ni = tree->nodes[ni].parent;
    }
}

void kdtree_nn_tour(KDTree *tree, const StippleSet *ss, Tour *tour) {
    const uint32_t n = ss->count;
    tour->count = n;
    tour->order = (uint32_t *)glorp_malloc((size_t)n * sizeof(uint32_t));
    tour->swap_count = 0u;
    tour->pass_count = 0u;
    tour->crossings_remaining = 0u;

    uint8_t *visited = (uint8_t *)glorp_calloc((size_t)n, 1u);

    /* Start from the stipple closest to (0, 0) for canonical orientation */
    uint32_t start = 0u;
    float best_origin_d2 = 1e30f;
    for (uint32_t i = 0u; i < n; i++) {
        float d2 = ss->px[i] * ss->px[i] + ss->py[i] * ss->py[i];
        if (d2 < best_origin_d2) {
            best_origin_d2 = d2;
            start = i;
        }
    }

    uint32_t cur = start;
    tour->order[0] = cur;
    kd_mark_visited(tree, visited, cur);

    for (uint32_t step = 1u; step < n; step++) {
        KDNNState st;
        st.visited = visited;
        st.qx = ss->px[cur];
        st.qy = ss->py[cur];
        st.best_d2 = 1e30f;
        st.best_idx = 0u;
        st.sp = 0;
        if (tree->root >= 0) {
            st.stack[st.sp++] = tree->root;
        }
        kd_nn_step(tree, ss, &st);
        cur = st.best_idx;
        tour->order[step] = cur;
        kd_mark_visited(tree, visited, cur);
    }

    glorp_free(visited);
}

typedef struct {
    uint32_t query_idx;
    float qx;
    float qy;
    uint32_t k;
    uint32_t count;
    uint32_t idx[TSP_KNN_K];
    float d2[TSP_KNN_K];
    int32_t sp;
    int32_t stack[64];
} KDKNNState;

static void kd_knn_insert(KDKNNState *st, uint32_t pid, float d2) {
    uint32_t cap = st->k;
    if (st->count == cap && d2 >= st->d2[cap - 1u]) return;

    uint32_t pos = (st->count < cap) ? st->count++ : (cap - 1u);
    while (pos > 0u && (d2 < st->d2[pos - 1u] || (d2 == st->d2[pos - 1u] && pid < st->idx[pos - 1u]))) {
        st->d2[pos]  = st->d2[pos - 1u];
        st->idx[pos] = st->idx[pos - 1u];
        pos--;
    }
    st->d2[pos]  = d2;
    st->idx[pos] = pid;
}

static void kd_knn_step(const KDTree *tree, const StippleSet *ss, KDKNNState *st) {
    if (st->sp <= 0) return;

    int32_t ni = st->stack[--st->sp];
    if (ni < 0) {
        __attribute__((musttail)) return kd_knn_step(tree, ss, st);
    }

    const KDNode *n = &tree->nodes[ni];
    float worst_d2 = (st->count < st->k) ? 1e30f : st->d2[st->k - 1u];
    if (kd_bbox_dist2(n, st->qx, st->qy) > worst_d2) {
        __attribute__((musttail)) return kd_knn_step(tree, ss, st);
    }

    uint32_t pid = n->point_idx;
    if (pid != st->query_idx) {
        float dx = ss->px[pid] - st->qx;
        float dy = ss->py[pid] - st->qy;
        kd_knn_insert(st, pid, dx * dx + dy * dy);
    }

    float diff = (n->axis == 0u) ? (st->qx - n->split_val) : (st->qy - n->split_val);
    int32_t near_c = (diff <= 0.0f) ? n->left : n->right;
    int32_t far_c  = (diff <= 0.0f) ? n->right : n->left;

    if (far_c >= 0 && st->sp < 63) st->stack[st->sp++] = far_c;
    if (near_c >= 0 && st->sp < 63) st->stack[st->sp++] = near_c;

    __attribute__((musttail)) return kd_knn_step(tree, ss, st);
}

void kdtree_knn(const KDTree *tree, const StippleSet *ss, uint32_t query_idx, uint32_t k, uint32_t *out_indices) {
    if (k > TSP_KNN_K) k = TSP_KNN_K;
    KDKNNState st;
    st.query_idx = query_idx;
    st.qx = ss->px[query_idx];
    st.qy = ss->py[query_idx];
    st.k = k;
    st.count = 0u;
    st.sp = 0;
    if (tree->root >= 0) {
        st.stack[st.sp++] = tree->root;
    }
    kd_knn_step(tree, ss, &st);
    for (uint32_t i = 0u; i < st.count; i++) {
        out_indices[i] = st.idx[i];
    }
}
