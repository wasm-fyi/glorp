#include "sw.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <wasm_simd128.h>

DenseWeightedGraph *make_dense_graph(int32_t n) {
    int32_t stride = (n + 3) & ~3;
    DenseWeightedGraph *g = (DenseWeightedGraph *)glorp_malloc(sizeof(DenseWeightedGraph));
    g->n = n;
    g->stride = stride;
    g->wmat = (int32_t *)glorp_calloc((size_t)(n * stride), sizeof(int32_t));
    g->orig_wmat = (int32_t *)glorp_calloc((size_t)(n * stride), sizeof(int32_t));
    return g;
}

void add_undirected_weight(DenseWeightedGraph *g, int32_t u, int32_t v, int32_t w) {
    if (u == v || w <= 0) return;
    g->wmat[u * g->stride + v] += w;
    g->wmat[v * g->stride + u] += w;
    g->orig_wmat[u * g->stride + v] += w;
    g->orig_wmat[v * g->stride + u] += w;
}

typedef struct {
    int32_t n;
    int32_t stride;
    int32_t *wmat;
    int32_t *merged;
    int32_t *in_a;
    int32_t *key;
    int32_t *grp_head;
    int32_t *grp_tail;
    int32_t *grp_next;
    int32_t best_cut;
    uint8_t *best_side;
} SWState;

static void record_best_partition(SWState *st, int32_t last_rep) {
    for (int32_t i = 0; i < st->n; ++i) st->best_side[i] = 0;
    for (int32_t v = st->grp_head[last_rep]; v != -1; v = st->grp_next[v]) {
        st->best_side[v] = 1;
    }
}

__attribute__((noinline))
static void sw_phase_tail(SWState *st, int32_t remaining) {
    if (remaining <= 1) return;

    const int32_t n = st->n;
    const int32_t stride = st->stride;

    // Reset phase arrays: in_a = merged (so already-merged vertices are masked out), key = 0
    const v128_t vzero = wasm_i32x4_splat(0);
    for (int32_t i = 0; i < stride; i += 4) {
        v128_t vm = wasm_v128_load(&st->merged[i]);
        wasm_v128_store(&st->in_a[i], vm);
        wasm_v128_store(&st->key[i], vzero);
    }

    int32_t prev_v = -1;
    int32_t last_v = -1;
    int32_t cut_of_phase = 0;

    for (int32_t step = 0; step < remaining; ++step) {
        // Select active vertex u with maximum key[u] using SIMD lane-wise candidate filtering
        int32_t best_u = -1;
        int32_t best_k = -1;
        for (int32_t i = 0; i < n; i += 4) {
            v128_t vk = wasm_v128_load(&st->key[i]);
            v128_t vin = wasm_v128_load(&st->in_a[i]); // 0 if available, -1 if already in A or merged
            v128_t neg1 = wasm_i32x4_splat(-1);
            // Relaxed laneselect picks -1 when vin != 0, else vk
            v128_t cand = wasm_i32x4_relaxed_laneselect(neg1, vk, vin);
            int32_t lanes[4];
            wasm_v128_store(lanes, cand);
            int32_t lim = (i + 4 <= n) ? 4 : (n - i);
            for (int32_t l = 0; l < lim; ++l) {
                if (lanes[l] > best_k) {
                    best_k = lanes[l];
                    best_u = i + l;
                }
            }
        }
        if (best_u < 0) break;

        st->in_a[best_u] = -1;
        prev_v = last_v;
        last_v = best_u;
        cut_of_phase = best_k;

        // Add row wmat[best_u * stride + ..] into key[..] using SIMD128
        const int32_t *row = &st->wmat[best_u * stride];
        for (int32_t i = 0; i < stride; i += 4) {
            v128_t vk = wasm_v128_load(&st->key[i]);
            v128_t vw = wasm_v128_load(&row[i]);
            wasm_v128_store(&st->key[i], wasm_i32x4_add(vk, vw));
        }
    }

    if (prev_v >= 0 && last_v >= 0) {
        if (cut_of_phase < st->best_cut) {
            st->best_cut = cut_of_phase;
            record_best_partition(st, last_v);
        }

        // Contract last_v into prev_v using SIMD128 row add + symmetric column update
        int32_t *row_p = &st->wmat[prev_v * stride];
        int32_t *row_l = &st->wmat[last_v * stride];
        for (int32_t i = 0; i < stride; i += 4) {
            v128_t vp = wasm_v128_load(&row_p[i]);
            v128_t vl = wasm_v128_load(&row_l[i]);
            wasm_v128_store(&row_p[i], wasm_i32x4_add(vp, vl));
        }
        row_p[prev_v] = 0;
        row_p[last_v] = 0;
        for (int32_t k = 0; k < n; ++k) {
            if (k != prev_v && k != last_v && !st->merged[k]) {
                st->wmat[k * stride + prev_v] = row_p[k];
            }
            st->wmat[k * stride + last_v] = 0;
        }
        st->merged[last_v] = -1;

        // Concatenate vertex group list of last_v onto prev_v
        st->grp_next[st->grp_tail[prev_v]] = st->grp_head[last_v];
        st->grp_tail[prev_v] = st->grp_tail[last_v];
    }

    __attribute__((musttail)) return sw_phase_tail(st, remaining - 1);
}

MinCutResult solve_stoer_wagner(DenseWeightedGraph *g) {
    const int32_t n = g->n;
    const int32_t stride = g->stride;

    int32_t *merged = (int32_t *)glorp_calloc((size_t)stride, sizeof(int32_t));
    int32_t *in_a = (int32_t *)glorp_malloc((size_t)stride * sizeof(int32_t));
    int32_t *key = (int32_t *)glorp_malloc((size_t)stride * sizeof(int32_t));
    int32_t *grp_head = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *grp_tail = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t *grp_next = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    uint8_t *best_side = (uint8_t *)glorp_calloc((size_t)n, 1);

    // Mask out padding lanes >= n
    for (int32_t i = n; i < stride; ++i) merged[i] = -1;
    for (int32_t i = 0; i < n; ++i) {
        grp_head[i] = i;
        grp_tail[i] = i;
        grp_next[i] = -1;
    }

    int32_t min_deg = 0x7fffffff;
    for (int32_t u = 0; u < n; ++u) {
        int32_t d = 0;
        for (int32_t v = 0; v < n; ++v) d += g->orig_wmat[u * stride + v];
        if (d < min_deg) min_deg = d;
    }

    SWState st = {
        n, stride, g->wmat, merged, in_a, key,
        grp_head, grp_tail, grp_next,
        0x7fffffff, best_side
    };
    sw_phase_tail(&st, n);

    // Directly audit the recovered bipartition weight against orig_wmat
    int32_t verified_cut = 0;
    int32_t side_a = 0;
    int32_t side_b = 0;
    for (int32_t u = 0; u < n; ++u) {
        if (best_side[u]) side_a++;
        else side_b++;
        for (int32_t v = u + 1; v < n; ++v) {
            if (best_side[u] != best_side[v]) {
                verified_cut += g->orig_wmat[u * stride + v];
            }
        }
    }
    if (verified_cut != st.best_cut || st.best_cut > min_deg || side_a == 0 || side_b == 0) {
        __builtin_trap();
    }

    uint64_t ph = XXH64(best_side, (size_t)n, 0x73776d696e637574ULL);

    glorp_free(merged);
    glorp_free(in_a);
    glorp_free(key);
    glorp_free(grp_head);
    glorp_free(grp_tail);
    glorp_free(grp_next);
    glorp_free(best_side);

    return (MinCutResult){
        st.best_cut, verified_cut, side_a, side_b, min_deg, ph
    };
}
