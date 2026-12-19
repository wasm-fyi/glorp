#include "kdtree64.h"
#include "glorp_shim.h"

static inline float pt_coord(const LidarPoint *p, int axis) {
    return axis == 0 ? p->x : (axis == 1 ? p->y : p->z);
}

/* Deterministic quickselect partitioning by coordinate axis */
static void partition_median(const LidarPoint *pts, int32_t *order,
                             int32_t left, int32_t right, int32_t k, int axis) {
    while (left < right) {
        int32_t mid = left + (right - left) / 2;
        float pivot = pt_coord(&pts[order[mid]], axis);
        int32_t i = left;
        int32_t j = right;
        while (i <= j) {
            while (pt_coord(&pts[order[i]], axis) < pivot) i++;
            while (pt_coord(&pts[order[j]], axis) > pivot) j--;
            if (i <= j) {
                int32_t tmp = order[i];
                order[i] = order[j];
                order[j] = tmp;
                i++;
                j--;
            }
        }
        if (k <= j) right = j;
        else if (k >= i) left = i;
        else break;
    }
}

static int64_t build_recursive(KDTree64 *tree, int32_t *order,
                               int32_t left, int32_t right, int depth) {
    if (left > right) return -1;
    int axis = depth % 3;
    int32_t mid = left + (right - left) / 2;
    if (left < right) {
        partition_median(tree->pts, order, left, right, mid, axis);
    }

    int64_t node_id = tree->num_nodes++;
    int32_t pidx = order[mid];
    const LidarPoint *p = &tree->pts[pidx];

    KDNode64 *nd = &tree->nodes[node_id];
    nd->x = p->x;
    nd->y = p->y;
    nd->z = p->z;
    nd->split_val = pt_coord(p, axis);
    nd->pt_idx = pidx;
    nd->axis = axis;
    nd->left = build_recursive(tree, order, left, mid - 1, depth + 1);
    nd->right = build_recursive(tree, order, mid + 1, right, depth + 1);
    return node_id;
}

void kdtree64_build(KDTree64 *tree, const LidarPoint *pts, int32_t count) {
    tree->pts = pts;
    tree->num_nodes = 0;
    tree->root = -1;
    tree->nodes = NULL;
    if (count <= 0) return;

    tree->nodes = (KDNode64 *)glorp_malloc((size_t)count * sizeof(KDNode64));
    int32_t *order = (int32_t *)glorp_malloc((size_t)count * sizeof(int32_t));
    if (!tree->nodes || !order) {
        glorp_free(tree->nodes);
        glorp_free(order);
        tree->nodes = NULL;
        return;
    }
    for (int32_t i = 0; i < count; i++) order[i] = i;
    tree->root = build_recursive(tree, order, 0, count - 1, 0);
    glorp_free(order);
}

void kdtree64_free(KDTree64 *tree) {
    if (tree->nodes) {
        glorp_free(tree->nodes);
        tree->nodes = NULL;
    }
    tree->num_nodes = 0;
    tree->root = -1;
}

/* Tail-call-optimized exact 1-NN descent state machine */
typedef struct {
    int64_t node_id;
    float min_plane_dist2;
} KDStackEntry;

typedef struct {
    const KDNode64 *nodes;
    float qx, qy, qz;
    float best_d2;
    int32_t best_idx;
    KDStackEntry stack[64];
    int32_t sp;
} KD1NNState;

__attribute__((noinline))
static int32_t kd_nn1_step(KD1NNState *st, int64_t node_id) {
    if (node_id < 0) {
        while (st->sp > 0) {
            KDStackEntry e = st->stack[--st->sp];
            if (e.min_plane_dist2 < st->best_d2) {
                __attribute__((musttail))
                return kd_nn1_step(st, e.node_id);
            }
        }
        return st->best_idx;
    }

    const KDNode64 *nd = &st->nodes[node_id];
    float d2 = loam_sqdist_relaxed(st->qx, st->qy, st->qz, nd->x, nd->y, nd->z);
    if (d2 < st->best_d2) {
        st->best_d2 = d2;
        st->best_idx = nd->pt_idx;
    }

    float qv = (nd->axis == 0) ? st->qx : ((nd->axis == 1) ? st->qy : st->qz);
    float diff = qv - nd->split_val;
    int64_t near_id = (diff <= 0.0f) ? nd->left : nd->right;
    int64_t far_id  = (diff <= 0.0f) ? nd->right : nd->left;
    float plane_d2 = diff * diff;

    if (far_id >= 0 && plane_d2 < st->best_d2 && st->sp < 64) {
        st->stack[st->sp].node_id = far_id;
        st->stack[st->sp].min_plane_dist2 = plane_d2;
        st->sp++;
    }

    __attribute__((musttail))
    return kd_nn1_step(st, near_id);
}

int32_t kdtree64_nearest1(const KDTree64 *tree, float qx, float qy, float qz, float *out_dist2) {
    if (!tree->nodes || tree->root < 0) {
        if (out_dist2) *out_dist2 = 1e30f;
        return -1;
    }
    KD1NNState st;
    st.nodes = tree->nodes;
    st.qx = qx; st.qy = qy; st.qz = qz;
    st.best_d2 = 1e30f;
    st.best_idx = -1;
    st.sp = 0;

    int32_t res = kd_nn1_step(&st, tree->root);
    if (out_dist2) *out_dist2 = st.best_d2;
    return res;
}

/* Tail-call-optimized K-NN search (keeps results sorted ascending by dist2) */
typedef struct {
    const KDNode64 *nodes;
    float qx, qy, qz;
    KDResult *res;
    KDStackEntry stack[64];
    int32_t sp;
} KDKNNState;

static inline void knn_insert(KDResult *res, int32_t idx, float d2) {
    if (d2 >= res->max_dist2) return;
    int32_t pos = res->count;
    if (pos < res->max_k) {
        res->count++;
    } else {
        if (d2 >= res->dist2[res->max_k - 1]) return;
        pos = res->max_k - 1;
    }
    while (pos > 0 && d2 < res->dist2[pos - 1]) {
        res->dist2[pos] = res->dist2[pos - 1];
        res->idx[pos] = res->idx[pos - 1];
        pos--;
    }
    res->dist2[pos] = d2;
    res->idx[pos] = idx;
    if (res->count == res->max_k && res->dist2[res->max_k - 1] < res->max_dist2) {
        res->max_dist2 = res->dist2[res->max_k - 1];
    }
}

__attribute__((noinline))
static int32_t kd_knn_step(KDKNNState *st, int64_t node_id) {
    if (node_id < 0) {
        while (st->sp > 0) {
            KDStackEntry e = st->stack[--st->sp];
            if (e.min_plane_dist2 < st->res->max_dist2) {
                __attribute__((musttail))
                return kd_knn_step(st, e.node_id);
            }
        }
        return st->res->count;
    }

    const KDNode64 *nd = &st->nodes[node_id];
    float d2 = loam_sqdist_relaxed(st->qx, st->qy, st->qz, nd->x, nd->y, nd->z);
    knn_insert(st->res, nd->pt_idx, d2);

    float qv = (nd->axis == 0) ? st->qx : ((nd->axis == 1) ? st->qy : st->qz);
    float diff = qv - nd->split_val;
    int64_t near_id = (diff <= 0.0f) ? nd->left : nd->right;
    int64_t far_id  = (diff <= 0.0f) ? nd->right : nd->left;
    float plane_d2 = diff * diff;

    if (far_id >= 0 && plane_d2 < st->res->max_dist2 && st->sp < 64) {
        st->stack[st->sp].node_id = far_id;
        st->stack[st->sp].min_plane_dist2 = plane_d2;
        st->sp++;
    }

    __attribute__((musttail))
    return kd_knn_step(st, near_id);
}

void kdtree64_knn(const KDTree64 *tree, float qx, float qy, float qz,
                  int32_t k, float max_dist2, KDResult *res) {
    res->count = 0;
    res->max_k = (k > KD_MAX_K) ? KD_MAX_K : k;
    res->max_dist2 = max_dist2;
    if (!tree->nodes || tree->root < 0 || res->max_k <= 0) return;

    KDKNNState st;
    st.nodes = tree->nodes;
    st.qx = qx; st.qy = qy; st.qz = qz;
    st.res = res;
    st.sp = 0;

    (void)kd_knn_step(&st, tree->root);
}
