#include "graph.h"
#include "glorp_shim.h"

Graph *graph_alloc(int32_t nvtxs, int32_t nedges) {
    Graph *g = (Graph *)glorp_malloc(sizeof(Graph));
    if (!g) return NULL;
    g->nvtxs = nvtxs;
    g->nedges = nedges;
    g->tvwgt = 0;
    g->xadj = (int32_t *)glorp_calloc((size_t)(nvtxs + 1), sizeof(int32_t));
    g->adjncy = (int32_t *)glorp_malloc((size_t)(nedges > 0 ? nedges : 1) * sizeof(int32_t));
    g->adjwgt = (int32_t *)glorp_malloc((size_t)(nedges > 0 ? nedges : 1) * sizeof(int32_t));
    g->vwgt = (int32_t *)glorp_malloc((size_t)(nvtxs > 0 ? nvtxs : 1) * sizeof(int32_t));
    if (!g->xadj || !g->adjncy || !g->adjwgt || !g->vwgt) {
        graph_free(g);
        return NULL;
    }
    return g;
}

void graph_free(Graph *g) {
    if (!g) return;
    glorp_free(g->xadj);
    glorp_free(g->adjncy);
    glorp_free(g->adjwgt);
    glorp_free(g->vwgt);
    glorp_free(g);
}

static int32_t compute_fem_weight(int32_t r1, int32_t c1, int32_t r2, int32_t c2, uint64_t *rng) {
    /* Multi-material stiffness map: strong ribs, weak fault zones, anisotropic regions */
    int32_t mr = (r1 + r2) >> 1;
    int32_t mc = (c1 + c2) >> 1;
    int32_t base = 4 + (int32_t)(glorp_splitmix64(rng) % 5u);

    /* Stiff structural blocks */
    if (((mr / 32) + (mc / 32)) % 2 == 0) {
        base += 4;
    }
    /* Diagonal low-stiffness fault line creates natural low-cut valleys */
    int32_t diag = mr - mc;
    if (diag < 0) diag = -diag;
    if (diag <= 3 || (mr >= 62 && mr <= 65) || (mc >= 62 && mc <= 65)) {
        base = 1 + (int32_t)(glorp_splitmix64(rng) % 2u);
    }
    /* Anisotropic horizontal bias in upper half, vertical in lower half */
    if (r1 == r2 && mr < 64) base += 3;
    if (c1 == c2 && mr >= 64) base += 3;
    return base;
}

Graph *graph_build_fem_mesh_16k(uint64_t seed) {
    const int32_t W = 128;
    const int32_t H = 128;
    const int32_t N = W * H; /* 16,384 nodes */
    /* Each node has up to 4 axial + 2 diagonal + occasional structural chord <= 8 neighbors */
    const int32_t max_edges = N * 8;

    int32_t *eu = (int32_t *)glorp_malloc((size_t)max_edges * sizeof(int32_t));
    int32_t *ev = (int32_t *)glorp_malloc((size_t)max_edges * sizeof(int32_t));
    int32_t *ew = (int32_t *)glorp_malloc((size_t)max_edges * sizeof(int32_t));
    int32_t *deg = (int32_t *)glorp_calloc((size_t)N, sizeof(int32_t));
    if (!eu || !ev || !ew || !deg) return NULL;

    uint64_t rng = seed;
    int32_t m = 0;

    for (int32_t r = 0; r < H; r++) {
        for (int32_t c = 0; c < W; c++) {
            int32_t u = r * W + c;
            /* East edge */
            if (c + 1 < W) {
                int32_t v = u + 1;
                int32_t w = compute_fem_weight(r, c, r, c + 1, &rng);
                eu[m] = u; ev[m] = v; ew[m] = w; m++;
                deg[u]++; deg[v]++;
            }
            /* South edge */
            if (r + 1 < H) {
                int32_t v = u + W;
                int32_t w = compute_fem_weight(r, c, r + 1, c, &rng);
                eu[m] = u; ev[m] = v; ew[m] = w; m++;
                deg[u]++; deg[v]++;
            }
            /* Finite-element alternating triangulation diagonal */
            if (r + 1 < H && c + 1 < W) {
                if (((r + c) & 1) == 0) {
                    int32_t v = (r + 1) * W + (c + 1);
                    int32_t w = compute_fem_weight(r, c, r + 1, c + 1, &rng);
                    eu[m] = u; ev[m] = v; ew[m] = w; m++;
                    deg[u]++; deg[v]++;
                } else {
                    int32_t u2 = r * W + (c + 1);
                    int32_t v2 = (r + 1) * W + c;
                    int32_t w = compute_fem_weight(r, c + 1, r + 1, c, &rng);
                    eu[m] = u2; ev[m] = v2; ew[m] = w; m++;
                    deg[u2]++; deg[v2]++;
                }
            }
            /* Local second-ring structural rib chord every 4th cell (makes mesh non-planar & richer) */
            if (r + 2 < H && c + 2 < W && ((r & 3) == 0) && ((c & 3) == 0)) {
                int32_t v = (r + 2) * W + (c + 2);
                int32_t w = 2 + (int32_t)(glorp_splitmix64(&rng) % 4u);
                eu[m] = u; ev[m] = v; ew[m] = w; m++;
                deg[u]++; deg[v]++;
            }
        }
    }

    Graph *g = graph_alloc(N, m * 2);
    if (!g) return NULL;

    int32_t *cur = (int32_t *)glorp_malloc((size_t)N * sizeof(int32_t));
    g->xadj[0] = 0;
    for (int32_t i = 0; i < N; i++) {
        g->xadj[i + 1] = g->xadj[i] + deg[i];
        cur[i] = g->xadj[i];
        /* Spatially varying nodal weights in [1, 4] */
        int32_t vw = 1 + (int32_t)(glorp_splitmix64(&rng) % 4u);
        g->vwgt[i] = vw;
        g->tvwgt += vw;
    }

    for (int32_t i = 0; i < m; i++) {
        int32_t u = eu[i];
        int32_t v = ev[i];
        int32_t w = ew[i];
        int32_t pu = cur[u]++;
        g->adjncy[pu] = v;
        g->adjwgt[pu] = w;
        int32_t pv = cur[v]++;
        g->adjncy[pv] = u;
        g->adjwgt[pv] = w;
    }

    glorp_free(cur);
    glorp_free(deg);
    glorp_free(ew);
    glorp_free(ev);
    glorp_free(eu);
    return g;
}

Graph *graph_extract_subgraph(const Graph *g, const int32_t *part, int32_t target_part, int32_t **out_orig_idx) {
    int32_t n = g->nvtxs;
    int32_t *rename = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    int32_t sub_n = 0;
    for (int32_t u = 0; u < n; u++) {
        if (part[u] == target_part) {
            rename[u] = sub_n++;
        } else {
            rename[u] = -1;
        }
    }

    int32_t *orig = (int32_t *)glorp_malloc((size_t)(sub_n > 0 ? sub_n : 1) * sizeof(int32_t));
    int32_t sub_m = 0;
    for (int32_t u = 0; u < n; u++) {
        int32_t su = rename[u];
        if (su < 0) continue;
        orig[su] = u;
        for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
            if (rename[g->adjncy[e]] >= 0) {
                sub_m++;
            }
        }
    }

    Graph *sub = graph_alloc(sub_n, sub_m);
    if (!sub) {
        glorp_free(orig);
        glorp_free(rename);
        return NULL;
    }

    int32_t pos = 0;
    sub->xadj[0] = 0;
    for (int32_t su = 0; su < sub_n; su++) {
        int32_t u = orig[su];
        sub->vwgt[su] = g->vwgt[u];
        sub->tvwgt += g->vwgt[u];
        for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
            int32_t sv = rename[g->adjncy[e]];
            if (sv >= 0) {
                sub->adjncy[pos] = sv;
                sub->adjwgt[pos] = g->adjwgt[e];
                pos++;
            }
        }
        sub->xadj[su + 1] = pos;
    }

    glorp_free(rename);
    *out_orig_idx = orig;
    return sub;
}

int64_t graph_compute_edge_cut(const Graph *g, const int32_t *part) {
    int64_t cut = 0;
    for (int32_t u = 0; u < g->nvtxs; u++) {
        int32_t pu = part[u];
        for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
            int32_t v = g->adjncy[e];
            if (part[v] != pu) {
                cut += (int64_t)g->adjwgt[e];
            }
        }
    }
    return cut / 2;
}

PartStats graph_evaluate_partition(const Graph *g, const int32_t *part, int32_t nparts) {
    PartStats st;
    st.edge_cut = 0;
    st.comm_vol = 0;
    st.min_pwgt = 0;
    st.max_pwgt = 0;
    st.imbalance_milli = 0;
    st.valid = 1;

    int64_t *pwgt = (int64_t *)glorp_calloc((size_t)nparts, sizeof(int64_t));
    int32_t *seen = (int32_t *)glorp_calloc((size_t)nparts, sizeof(int32_t));
    int32_t stamp = 0;

    int64_t total_w = 0;
    for (int32_t u = 0; u < g->nvtxs; u++) {
        int32_t pu = part[u];
        if (pu < 0 || pu >= nparts) {
            st.valid = 0;
            glorp_free(seen);
            glorp_free(pwgt);
            return st;
        }
        pwgt[pu] += (int64_t)g->vwgt[u];
        total_w += (int64_t)g->vwgt[u];

        stamp++;
        seen[pu] = stamp;
        for (int32_t e = g->xadj[u]; e < g->xadj[u + 1]; e++) {
            int32_t pv = part[g->adjncy[e]];
            if (pv != pu) {
                st.edge_cut += (int64_t)g->adjwgt[e];
                if (seen[pv] != stamp) {
                    seen[pv] = stamp;
                    st.comm_vol += (int64_t)g->vwgt[u];
                }
            }
        }
    }
    st.edge_cut /= 2;

    if (total_w != g->tvwgt) st.valid = 0;
    st.min_pwgt = pwgt[0];
    st.max_pwgt = pwgt[0];
    for (int32_t p = 1; p < nparts; p++) {
        if (pwgt[p] < st.min_pwgt) st.min_pwgt = pwgt[p];
        if (pwgt[p] > st.max_pwgt) st.max_pwgt = pwgt[p];
    }
    if (g->tvwgt > 0) {
        st.imbalance_milli = (int32_t)((st.max_pwgt * (int64_t)nparts * 1000LL) / g->tvwgt);
    }

    glorp_free(seen);
    glorp_free(pwgt);
    return st;
}
