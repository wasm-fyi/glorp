#include "chiba.h"
#include "xxhash.h"
#include <stdlib.h>
#include <string.h>
#include <wasm_simd128.h>

static int cmp_edge_pair(const void *a, const void *b) {
    const EdgePair *ea = (const EdgePair *)a;
    const EdgePair *eb = (const EdgePair *)b;
    if (ea->u != eb->u) return (ea->u < eb->u) ? -1 : 1;
    if (ea->v != eb->v) return (ea->v < eb->v) ? -1 : 1;
    return 0;
}

static int cmp_i32(const void *a, const void *b) {
    int32_t x = *(const int32_t *)a;
    int32_t y = *(const int32_t *)b;
    return (x < y) ? -1 : (x > y ? 1 : 0);
}

ChibaGraph *chiba_build_from_edges(int32_t n, const EdgePair *edges, int32_t num_raw) {
    EdgePair *norm = (EdgePair *)glorp_malloc((size_t)(num_raw > 0 ? num_raw : 1) * sizeof(EdgePair));
    int32_t cnt = 0;
    for (int32_t i = 0; i < num_raw; i++) {
        int32_t u = edges[i].u;
        int32_t v = edges[i].v;
        if (u == v || u < 0 || v < 0 || u >= n || v >= n) continue;
        if (u > v) {
            int32_t t = u;
            u = v;
            v = t;
        }
        norm[cnt].u = u;
        norm[cnt].v = v;
        cnt++;
    }
    if (cnt > 1) {
        qsort(norm, (size_t)cnt, sizeof(EdgePair), cmp_edge_pair);
    }

    // Deduplicate undirected edges
    int32_t m = 0;
    for (int32_t i = 0; i < cnt; i++) {
        if (i == 0 || norm[i].u != norm[i - 1].u || norm[i].v != norm[i - 1].v) {
            norm[m++] = norm[i];
        }
    }

    ChibaGraph *g = (ChibaGraph *)glorp_malloc(sizeof(ChibaGraph));
    g->n = n;
    g->m = m;
    g->deg = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    for (int32_t i = 0; i < m; i++) {
        g->deg[norm[i].u]++;
        g->deg[norm[i].v]++;
    }

    // Orient edges from lower (deg, id) to higher (deg, id)
    int32_t *dag_deg = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    for (int32_t i = 0; i < m; i++) {
        int32_t u = norm[i].u;
        int32_t v = norm[i].v;
        int u_lt_v = (g->deg[u] < g->deg[v]) || (g->deg[u] == g->deg[v] && u < v);
        if (u_lt_v) {
            dag_deg[u]++;
        } else {
            dag_deg[v]++;
        }
    }

    g->dag_off = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    g->dag_off[0] = 0;
    for (int32_t i = 0; i < n; i++) {
        g->dag_off[i + 1] = g->dag_off[i] + dag_deg[i];
    }
    g->dag_adj = (int32_t *)glorp_malloc((size_t)(m > 0 ? m : 1) * sizeof(int32_t));
    int32_t *cursor = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    memcpy(cursor, g->dag_off, (size_t)n * sizeof(int32_t));

    for (int32_t i = 0; i < m; i++) {
        int32_t u = norm[i].u;
        int32_t v = norm[i].v;
        int u_lt_v = (g->deg[u] < g->deg[v]) || (g->deg[u] == g->deg[v] && u < v);
        if (u_lt_v) {
            g->dag_adj[cursor[u]++] = v;
        } else {
            g->dag_adj[cursor[v]++] = u;
        }
    }

    // Sort each vertex's outgoing DAG neighbor list ascending for two-pointer intersection
    for (int32_t u = 0; u < n; u++) {
        int32_t start = g->dag_off[u];
        int32_t len = g->dag_off[u + 1] - start;
        if (len > 1) {
            qsort(&g->dag_adj[start], (size_t)len, sizeof(int32_t), cmp_i32);
        }
    }

    return g;
}

/* Tail-recursive sorted two-pointer DAG intersection (Wasm 3.0 return_call) */
static uint64_t intersect_tail(
    const int32_t *a, int32_t ia, int32_t na,
    const int32_t *b, int32_t ib, int32_t nb,
    int32_t u, int32_t v, int32_t *tri_b, uint64_t acc
) {
    if (ia >= na || ib >= nb) {
        return acc;
    }
    int32_t xa = a[ia];
    int32_t xb = b[ib];
    if (xa == xb) {
        tri_b[u]++;
        tri_b[v]++;
        tri_b[xa]++;
        __attribute__((musttail))
        return intersect_tail(a, ia + 1, na, b, ib + 1, nb, u, v, tri_b, acc + 1ULL);
    } else if (xa < xb) {
        __attribute__((musttail))
        return intersect_tail(a, ia + 1, na, b, ib, nb, u, v, tri_b, acc);
    } else {
        __attribute__((musttail))
        return intersect_tail(a, ia, na, b, ib + 1, nb, u, v, tri_b, acc);
    }
}

ChibaMetrics chiba_count_and_cluster(const ChibaGraph *g) {
    int32_t n = g->n;
    int32_t *tri_a = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *tri_b = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    int32_t *mark = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) mark[i] = -1;

    // Method 1: Chiba-Nishizeki O(m^(3/2)) marker-array intersection
    uint64_t total_a = 0;
    for (int32_t u = 0; u < n; u++) {
        int32_t u0 = g->dag_off[u];
        int32_t u1 = g->dag_off[u + 1];
        for (int32_t i = u0; i < u1; i++) {
            mark[g->dag_adj[i]] = u;
        }
        for (int32_t i = u0; i < u1; i++) {
            int32_t v = g->dag_adj[i];
            int32_t v0 = g->dag_off[v];
            int32_t v1 = g->dag_off[v + 1];
            for (int32_t j = v0; j < v1; j++) {
                int32_t w = g->dag_adj[j];
                if (mark[w] == u) {
                    tri_a[u]++;
                    tri_a[v]++;
                    tri_a[w]++;
                    total_a++;
                }
            }
        }
    }

    // Method 2: Tail-recursive sorted two-pointer intersection
    uint64_t total_b = 0;
    for (int32_t u = 0; u < n; u++) {
        int32_t u0 = g->dag_off[u];
        int32_t u1 = g->dag_off[u + 1];
        int32_t nu = u1 - u0;
        const int32_t *au = &g->dag_adj[u0];
        for (int32_t i = u0; i < u1; i++) {
            int32_t v = g->dag_adj[i];
            int32_t v0 = g->dag_off[v];
            int32_t v1 = g->dag_off[v + 1];
            total_b += intersect_tail(au, 0, nu, &g->dag_adj[v0], 0, v1 - v0, u, v, tri_b, 0ULL);
        }
    }

    if (total_a != total_b) {
        __builtin_trap();
    }
    for (int32_t i = 0; i < n; i++) {
        if (tri_a[i] != tri_b[i]) {
            __builtin_trap();
        }
    }

    // Compute per-vertex local clustering coefficients using relaxed-SIMD
    float *clust = (float *)glorp_calloc((size_t)((n + 3) & ~3), sizeof(float));
    int32_t *deg_pad = (int32_t *)glorp_calloc((size_t)((n + 3) & ~3), sizeof(int32_t));
    int32_t *tri_pad = (int32_t *)glorp_calloc((size_t)((n + 3) & ~3), sizeof(int32_t));
    memcpy(deg_pad, g->deg, (size_t)n * sizeof(int32_t));
    memcpy(tri_pad, tri_a, (size_t)n * sizeof(int32_t));

    const v128_t one_i = wasm_i32x4_splat(1);
    const v128_t two_f = wasm_f32x4_splat(2.0f);
    const v128_t zero_f = wasm_f32x4_splat(0.0f);
    const v128_t eps_f = wasm_f32x4_splat(1.0f);

    uint64_t total_wedges = 0;
    for (int32_t i = 0; i < n; i++) {
        int64_t d = (int64_t)g->deg[i];
        if (d >= 2) {
            total_wedges += (uint64_t)(d * (d - 1) / 2);
        }
    }

    for (int32_t i = 0; i < n; i += 4) {
        v128_t dv = wasm_v128_load(&deg_pad[i]);
        v128_t tv = wasm_v128_load(&tri_pad[i]);
        v128_t dm1 = wasm_i32x4_sub(dv, one_i);
        v128_t denom_i = wasm_i32x4_mul(dv, dm1);
        v128_t valid = wasm_i32x4_gt(dv, one_i);
        v128_t denom_safe = wasm_i32x4_relaxed_laneselect(denom_i, one_i, valid);
        v128_t num_f = wasm_f32x4_mul(two_f, wasm_f32x4_convert_i32x4(tv));
        v128_t den_f = wasm_f32x4_convert_i32x4(denom_safe);
        v128_t ratio = wasm_f32x4_div(num_f, den_f);
        // Clamp clustering coeff with relaxed_laneselect and accumulate bias check via relaxed_madd
        v128_t res = wasm_i32x4_relaxed_laneselect(ratio, zero_f, valid);
        res = wasm_f32x4_relaxed_madd(res, eps_f, zero_f);
        wasm_v128_store(&clust[i], res);
    }

    // Quantize clustering coefficients to fixed-point millesimals for bit-exact hashing
    int32_t *clust_q = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; i++) {
        clust_q[i] = (int32_t)(clust[i] * 100000.0f + 0.5f);
    }

    ChibaMetrics out;
    out.total_triangles = total_a;
    out.total_wedges = total_wedges;
    out.transitivity = (total_wedges > 0) ? (float)(3.0 * (double)total_a / (double)total_wedges) : 0.0f;
    out.tri_hash = XXH64(tri_a, (size_t)n * sizeof(int32_t), 0xC41BA001ULL);
    out.clust_hash = XXH64(clust_q, (size_t)n * sizeof(int32_t), 0xC41BA002ULL);
    return out;
}

ChibaGraph *gen_barabasi_albert(int32_t n, int32_t m_attach, uint64_t seed) {
    uint64_t rng = seed;
    int32_t max_edges = n * m_attach + m_attach * m_attach;
    EdgePair *edges = (EdgePair *)glorp_malloc((size_t)max_edges * sizeof(EdgePair));
    int32_t *stubs = (int32_t *)glorp_malloc((size_t)(max_edges * 2) * sizeof(int32_t));
    int32_t ec = 0, sc = 0;

    // Seed clique of size m_attach + 1
    int32_t m0 = m_attach + 1;
    for (int32_t i = 0; i < m0; i++) {
        for (int32_t j = i + 1; j < m0; j++) {
            edges[ec++] = (EdgePair){i, j};
            stubs[sc++] = i;
            stubs[sc++] = j;
        }
    }
    for (int32_t v = m0; v < n; v++) {
        for (int32_t k = 0; k < m_attach; k++) {
            int32_t idx = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)sc);
            int32_t target = stubs[idx];
            edges[ec++] = (EdgePair){v, target};
            stubs[sc++] = v;
            stubs[sc++] = target;
        }
    }
    return chiba_build_from_edges(n, edges, ec);
}

ChibaGraph *gen_watts_strogatz(int32_t n, int32_t k_half, uint64_t seed) {
    uint64_t rng = seed;
    int32_t max_edges = n * k_half;
    EdgePair *edges = (EdgePair *)glorp_malloc((size_t)max_edges * sizeof(EdgePair));
    int32_t ec = 0;
    for (int32_t i = 0; i < n; i++) {
        for (int32_t d = 1; d <= k_half; d++) {
            int32_t j = (i + d) % n;
            if ((glorp_splitmix64(&rng) % 100ULL) < 12ULL) {
                j = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
            }
            edges[ec++] = (EdgePair){i, j};
        }
    }
    return chiba_build_from_edges(n, edges, ec);
}

ChibaGraph *gen_planted_cliques(int32_t num_cliques, int32_t clique_sz, uint64_t seed) {
    uint64_t rng = seed;
    int32_t n = num_cliques * clique_sz;
    int32_t max_edges = num_cliques * clique_sz * clique_sz + n * 2;
    EdgePair *edges = (EdgePair *)glorp_malloc((size_t)max_edges * sizeof(EdgePair));
    int32_t ec = 0;
    for (int32_t c = 0; c < num_cliques; c++) {
        int32_t base = c * clique_sz;
        for (int32_t i = 0; i < clique_sz; i++) {
            for (int32_t j = i + 1; j < clique_sz; j++) {
                edges[ec++] = (EdgePair){base + i, base + j};
            }
        }
        int32_t next_base = ((c + 1) % num_cliques) * clique_sz;
        edges[ec++] = (EdgePair){base, next_base};
        edges[ec++] = (EdgePair){base + 1, next_base + 1};
        edges[ec++] = (EdgePair){base, next_base + 1};
    }
    for (int32_t i = 0; i < n; i++) {
        int32_t a = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        int32_t b = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        edges[ec++] = (EdgePair){a, b};
    }
    return chiba_build_from_edges(n, edges, ec);
}

ChibaGraph *gen_tri_grid(int32_t rows, int32_t cols) {
    int32_t n = rows * cols;
    EdgePair *edges = (EdgePair *)glorp_malloc((size_t)(n * 4) * sizeof(EdgePair));
    int32_t ec = 0;
    for (int32_t r = 0; r < rows; r++) {
        for (int32_t c = 0; c < cols; c++) {
            int32_t u = r * cols + c;
            if (c + 1 < cols) edges[ec++] = (EdgePair){u, u + 1};
            if (r + 1 < rows) edges[ec++] = (EdgePair){u, u + cols};
            if (r + 1 < rows && c + 1 < cols) edges[ec++] = (EdgePair){u, u + cols + 1};
        }
    }
    return chiba_build_from_edges(n, edges, ec);
}

ChibaGraph *gen_erdos_renyi(int32_t n, uint32_t thresh_pct, uint64_t seed) {
    uint64_t rng = seed;
    int32_t cap = (n * (n - 1)) / 2;
    EdgePair *edges = (EdgePair *)glorp_malloc((size_t)cap * sizeof(EdgePair));
    int32_t ec = 0;
    for (int32_t i = 0; i < n; i++) {
        for (int32_t j = i + 1; j < n; j++) {
            if ((uint32_t)(glorp_splitmix64(&rng) % 100ULL) < thresh_pct) {
                edges[ec++] = (EdgePair){i, j};
            }
        }
    }
    return chiba_build_from_edges(n, edges, ec);
}
