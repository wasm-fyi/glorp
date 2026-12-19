#include "hld_rmq.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

HldTree *hld_create(uint32_t n) {
    HldTree *t = (HldTree *)glorp_calloc(1, sizeof(HldTree));
    t->n = n;
    t->edge_cnt = 0;

    t->head = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    for (uint32_t i = 0; i < n; i++) t->head[i] = -1;
    t->to = (int32_t *)glorp_malloc(2 * n * sizeof(int32_t));
    t->next = (int32_t *)glorp_malloc(2 * n * sizeof(int32_t));

    t->node_val = (int32_t *)glorp_calloc(n, sizeof(int32_t));
    t->parent = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    t->depth = (int32_t *)glorp_calloc(n, sizeof(int32_t));
    t->sz = (int32_t *)glorp_calloc(n, sizeof(int32_t));
    t->heavy = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    t->chain_head = (int32_t *)glorp_calloc(n, sizeof(int32_t));
    t->tin = (int32_t *)glorp_calloc(n, sizeof(int32_t));
    t->tout = (int32_t *)glorp_calloc(n, sizeof(int32_t));
    t->flat_node = (int32_t *)glorp_calloc(n, sizeof(int32_t));

    uint32_t euler_cap = 2 * n + 4;
    t->euler_node = (int32_t *)glorp_calloc(euler_cap, sizeof(int32_t));
    t->euler_depth = (int32_t *)glorp_calloc(euler_cap, sizeof(int32_t));
    t->first_occ = (int32_t *)glorp_malloc(n * sizeof(int32_t));
    t->lg2 = (int32_t *)glorp_calloc(euler_cap + 1, sizeof(int32_t));
    for (uint32_t i = 2; i <= euler_cap; i++) {
        t->lg2[i] = t->lg2[i >> 1] + 1;
    }

    t->seg_sum = (int32_t *)glorp_calloc(2 * n, sizeof(int32_t));
    t->seg_max = (int32_t *)glorp_calloc(2 * n, sizeof(int32_t));
    t->seg_xor = (uint32_t *)glorp_calloc(2 * n, sizeof(uint32_t));
    return t;
}

void hld_add_edge(HldTree *t, int32_t u, int32_t v) {
    uint32_t e0 = t->edge_cnt++;
    t->to[e0] = v;
    t->next[e0] = t->head[u];
    t->head[u] = (int32_t)e0;

    uint32_t e1 = t->edge_cnt++;
    t->to[e1] = u;
    t->next[e1] = t->head[v];
    t->head[v] = (int32_t)e1;
}

void hld_set_init_val(HldTree *t, int32_t u, int32_t val) {
    t->node_val[u] = val;
}

typedef struct {
    int32_t u;
    int32_t edge;
    int32_t state; // 0 = enter, 1 = iterating children, 2 = returning from child
    int32_t child;
} DfsFrame;

static void build_dfs1_euler(HldTree *t, int32_t root) {
    uint32_t n = t->n;
    DfsFrame *stk = (DfsFrame *)glorp_malloc((n + 4) * sizeof(DfsFrame));
    int32_t sp = 0;

    for (uint32_t i = 0; i < n; i++) {
        t->parent[i] = -1;
        t->heavy[i] = -1;
        t->first_occ[i] = -1;
    }

    uint32_t ep = 0;
    stk[sp++] = (DfsFrame){ .u = root, .edge = t->head[root], .state = 0, .child = -1 };
    t->depth[root] = 0;

    while (sp > 0) {
        DfsFrame *f = &stk[sp - 1];
        int32_t u = f->u;

        if (f->state == 0) {
            t->sz[u] = 1;
            t->first_occ[u] = (int32_t)ep;
            t->euler_node[ep] = u;
            t->euler_depth[ep] = t->depth[u];
            ep++;
            f->state = 1;
        } else if (f->state == 2) {
            int32_t c = f->child;
            t->sz[u] += t->sz[c];
            if (t->heavy[u] == -1 || t->sz[c] > t->sz[t->heavy[u]]) {
                t->heavy[u] = c;
            }
            // Record Euler return to u
            t->euler_node[ep] = u;
            t->euler_depth[ep] = t->depth[u];
            ep++;
            f->state = 1;
        }

        // Advance edge list to next non-parent neighbor
        int32_t e = f->edge;
        int32_t p = t->parent[u];
        while (e != -1 && t->to[e] == p) {
            e = t->next[e];
        }
        if (e != -1) {
            int32_t v = t->to[e];
            f->edge = t->next[e];
            f->child = v;
            f->state = 2;
            t->parent[v] = u;
            t->depth[v] = t->depth[u] + 1;
            stk[sp++] = (DfsFrame){ .u = v, .edge = t->head[v], .state = 0, .child = -1 };
        } else {
            sp--;
        }
    }
    t->euler_len = ep;
}

typedef struct {
    int32_t u;
    int32_t ch;
    int32_t edge;
    uint8_t phase; // 0 = enter, 1 = pushed heavy, 2 = iterating light
} HldFrame;

static void build_dfs2_hld(HldTree *t, int32_t root) {
    uint32_t n = t->n;
    HldFrame *stk = (HldFrame *)glorp_malloc((n + 4) * sizeof(HldFrame));
    int32_t sp = 0;
    int32_t timer = 0;

    stk[sp++] = (HldFrame){ .u = root, .ch = root, .edge = t->head[root], .phase = 0 };
    while (sp > 0) {
        HldFrame *f = &stk[sp - 1];
        int32_t u = f->u;

        if (f->phase == 0) {
            t->chain_head[u] = f->ch;
            t->tin[u] = timer;
            t->flat_node[timer] = u;
            timer++;
            f->phase = 1;
            if (t->heavy[u] != -1) {
                int32_t hv = t->heavy[u];
                stk[sp++] = (HldFrame){ .u = hv, .ch = f->ch, .edge = t->head[hv], .phase = 0 };
                continue;
            }
        }

        int32_t e = f->edge;
        int32_t p = t->parent[u];
        int32_t hv = t->heavy[u];
        while (e != -1 && (t->to[e] == p || t->to[e] == hv)) {
            e = t->next[e];
        }
        if (e != -1) {
            int32_t v = t->to[e];
            f->edge = t->next[e];
            stk[sp++] = (HldFrame){ .u = v, .ch = v, .edge = t->head[v], .phase = 0 };
        } else {
            t->tout[u] = timer - 1;
            sp--;
        }
    }
}

void hld_build(HldTree *t, int32_t root) {
    build_dfs1_euler(t, root);
    build_dfs2_hld(t, root);

    uint32_t n = t->n;
    uint32_t elen = t->euler_len;

    // 1. Build O(1) RMQ Sparse Table for Euler-tour LCA
    uint32_t lk = (uint32_t)t->lg2[elen] + 1;
    t->lca_k_max = lk;
    t->st_lca = (int32_t *)glorp_malloc(lk * elen * sizeof(int32_t));
    for (uint32_t i = 0; i < elen; i++) {
        t->st_lca[i] = (int32_t)i;
    }
    for (uint32_t k = 1; k < lk; k++) {
        uint32_t half = 1u << (k - 1);
        uint32_t span = 1u << k;
        int32_t *prev_row = &t->st_lca[(k - 1) * elen];
        int32_t *cur_row = &t->st_lca[k * elen];
        for (uint32_t i = 0; i + span <= elen; i++) {
            int32_t a = prev_row[i];
            int32_t b = prev_row[i + half];
            cur_row[i] = t->euler_depth[a] <= t->euler_depth[b] ? a : b;
        }
    }

    // 2. Build static HLD flat-array Sparse Table using SIMD128 max over 4 elements at once
    uint32_t fk = (uint32_t)t->lg2[n] + 1;
    t->flat_k_max = fk;
    t->st_flat_max = (int32_t *)glorp_malloc(fk * n * sizeof(int32_t));
    for (uint32_t i = 0; i < n; i++) {
        t->st_flat_max[i] = t->node_val[t->flat_node[i]];
    }
    for (uint32_t k = 1; k < fk; k++) {
        uint32_t half = 1u << (k - 1);
        uint32_t span = 1u << k;
        int32_t *prev_row = &t->st_flat_max[(k - 1) * n];
        int32_t *cur_row = &t->st_flat_max[k * n];
        uint32_t limit = n >= span ? (n - span + 1) : 0;
        uint32_t i = 0;
        for (; i + 4 <= limit; i += 4) {
            v128_t va = wasm_v128_load(&prev_row[i]);
            v128_t vb = wasm_v128_load(&prev_row[i + half]);
            v128_t vm = wasm_i32x4_max(va, vb);
            wasm_v128_store(&cur_row[i], vm);
        }
        for (; i < limit; i++) {
            int32_t a = prev_row[i];
            int32_t b = prev_row[i + half];
            cur_row[i] = a > b ? a : b;
        }
    }

    // 3. Build iterative Segment Tree over HLD flat array
    for (uint32_t i = 0; i < n; i++) {
        int32_t v = t->node_val[t->flat_node[i]];
        t->seg_sum[n + i] = v;
        t->seg_max[n + i] = v;
        t->seg_xor[n + i] = (uint32_t)v;
    }
    for (uint32_t i = n - 1; i >= 1; i--) {
        uint32_t lc = i << 1;
        uint32_t rc = lc | 1u;
        t->seg_sum[i] = t->seg_sum[lc] + t->seg_sum[rc];
        t->seg_max[i] = t->seg_max[lc] > t->seg_max[rc] ? t->seg_max[lc] : t->seg_max[rc];
        t->seg_xor[i] = t->seg_xor[lc] ^ t->seg_xor[rc];
    }
}

int32_t hld_lca_rmq(const HldTree *t, int32_t u, int32_t v) {
    int32_t l = t->first_occ[u];
    int32_t r = t->first_occ[v];
    if (l > r) { int32_t tmp = l; l = r; r = tmp; }
    uint32_t len = (uint32_t)(r - l + 1);
    uint32_t k = (uint32_t)t->lg2[len];
    const int32_t *row = &t->st_lca[k * t->euler_len];
    int32_t a = row[l];
    int32_t b = row[r - (1 << k) + 1];
    int32_t best = t->euler_depth[a] <= t->euler_depth[b] ? a : b;
    return t->euler_node[best];
}

int32_t hld_lca_walk(const HldTree *t, int32_t u, int32_t v) {
    while (t->chain_head[u] != t->chain_head[v]) {
        if (t->depth[t->chain_head[u]] < t->depth[t->chain_head[v]]) {
            int32_t tmp = u; u = v; v = tmp;
        }
        u = t->parent[t->chain_head[u]];
    }
    return t->depth[u] < t->depth[v] ? u : v;
}

void hld_update_node(HldTree *t, int32_t u, int32_t new_val) {
    t->node_val[u] = new_val;
    uint32_t pos = t->n + (uint32_t)t->tin[u];
    t->seg_sum[pos] = new_val;
    t->seg_max[pos] = new_val;
    t->seg_xor[pos] = (uint32_t)new_val;
    for (uint32_t i = pos >> 1; i >= 1; i >>= 1) {
        uint32_t lc = i << 1;
        uint32_t rc = lc | 1u;
        t->seg_sum[i] = t->seg_sum[lc] + t->seg_sum[rc];
        t->seg_max[i] = t->seg_max[lc] > t->seg_max[rc] ? t->seg_max[lc] : t->seg_max[rc];
        t->seg_xor[i] = t->seg_xor[lc] ^ t->seg_xor[rc];
    }
}

static PathAgg seg_query(const HldTree *t, int32_t l_in, int32_t r_in) {
    uint32_t n = t->n;
    uint32_t l = n + (uint32_t)l_in;
    uint32_t r = n + (uint32_t)r_in + 1u;
    PathAgg res = { .sum = 0, .max_val = -2147483647 - 1, .xor_val = 0 };
    while (l < r) {
        if (l & 1u) {
            res.sum += t->seg_sum[l];
            if (t->seg_max[l] > res.max_val) res.max_val = t->seg_max[l];
            res.xor_val ^= t->seg_xor[l];
            l++;
        }
        if (r & 1u) {
            r--;
            res.sum += t->seg_sum[r];
            if (t->seg_max[r] > res.max_val) res.max_val = t->seg_max[r];
            res.xor_val ^= t->seg_xor[r];
        }
        l >>= 1;
        r >>= 1;
    }
    return res;
}

PathAgg hld_query_path(const HldTree *t, int32_t u, int32_t v) {
    PathAgg acc = { .sum = 0, .max_val = -2147483647 - 1, .xor_val = 0 };
    while (t->chain_head[u] != t->chain_head[v]) {
        if (t->depth[t->chain_head[u]] < t->depth[t->chain_head[v]]) {
            int32_t tmp = u; u = v; v = tmp;
        }
        PathAgg seg = seg_query(t, t->tin[t->chain_head[u]], t->tin[u]);
        acc.sum += seg.sum;
        if (seg.max_val > acc.max_val) acc.max_val = seg.max_val;
        acc.xor_val ^= seg.xor_val;
        u = t->parent[t->chain_head[u]];
    }
    if (t->depth[u] > t->depth[v]) {
        int32_t tmp = u; u = v; v = tmp;
    }
    PathAgg last = seg_query(t, t->tin[u], t->tin[v]);
    acc.sum += last.sum;
    if (last.max_val > acc.max_val) acc.max_val = last.max_val;
    acc.xor_val ^= last.xor_val;
    return acc;
}

static inline int32_t flat_rmq_max(const HldTree *t, int32_t l, int32_t r) {
    uint32_t len = (uint32_t)(r - l + 1);
    uint32_t k = (uint32_t)t->lg2[len];
    const int32_t *row = &t->st_flat_max[k * t->n];
    int32_t a = row[l];
    int32_t b = row[r - (1 << k) + 1];
    return a > b ? a : b;
}

int32_t hld_query_path_static_rmq(const HldTree *t, int32_t u, int32_t v) {
    int32_t best = -2147483647 - 1;
    while (t->chain_head[u] != t->chain_head[v]) {
        if (t->depth[t->chain_head[u]] < t->depth[t->chain_head[v]]) {
            int32_t tmp = u; u = v; v = tmp;
        }
        int32_t m = flat_rmq_max(t, t->tin[t->chain_head[u]], t->tin[u]);
        if (m > best) best = m;
        u = t->parent[t->chain_head[u]];
    }
    if (t->depth[u] > t->depth[v]) {
        int32_t tmp = u; u = v; v = tmp;
    }
    int32_t m = flat_rmq_max(t, t->tin[u], t->tin[v]);
    return m > best ? m : best;
}

PathAgg hld_query_subtree(const HldTree *t, int32_t u) {
    return seg_query(t, t->tin[u], t->tout[u]);
}

int32_t hld_simd_flat_max(const HldTree *t, uint32_t l, uint32_t r) {
    v128_t vmax = wasm_i32x4_splat(-2147483647 - 1);
    uint32_t i = l;
    const int32_t *base = &t->seg_max[t->n];
    for (; i + 4 <= r + 1; i += 4) {
        v128_t v = wasm_v128_load(&base[i]);
        vmax = wasm_i32x4_max(vmax, v);
    }
    int32_t best = wasm_i32x4_extract_lane(vmax, 0);
    int32_t l1 = wasm_i32x4_extract_lane(vmax, 1);
    int32_t l2 = wasm_i32x4_extract_lane(vmax, 2);
    int32_t l3 = wasm_i32x4_extract_lane(vmax, 3);
    if (l1 > best) best = l1;
    if (l2 > best) best = l2;
    if (l3 > best) best = l3;
    for (; i <= r; i++) {
        if (base[i] > best) best = base[i];
    }
    return best;
}
