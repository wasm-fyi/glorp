#include "spec.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

LapGraph *build_lap_graph(int32_t n, WEdge *edges, int32_t m) {
    LapGraph *g = (LapGraph *)glorp_malloc(sizeof(LapGraph));
    g->n = n;
    g->m = m;
    g->edges = edges;
    g->head = (int32_t *)glorp_malloc((size_t)(n + 1) * sizeof(int32_t));
    g->adj = (AdjItem *)glorp_malloc((size_t)(2 * m) * sizeof(AdjItem));
    g->diag = (double *)glorp_calloc((size_t)n, sizeof(double));

    int32_t *deg = (int32_t *)glorp_calloc((size_t)n, sizeof(int32_t));
    for (int32_t i = 0; i < m; ++i) {
        deg[edges[i].u]++;
        deg[edges[i].v]++;
        g->diag[edges[i].u] += edges[i].w;
        g->diag[edges[i].v] += edges[i].w;
    }
    g->head[0] = 0;
    for (int32_t i = 0; i < n; ++i) {
        g->head[i + 1] = g->head[i] + deg[i];
    }
    int32_t *cur = (int32_t *)glorp_malloc((size_t)n * sizeof(int32_t));
    for (int32_t i = 0; i < n; ++i) cur[i] = g->head[i];
    for (int32_t i = 0; i < m; ++i) {
        int32_t u = edges[i].u;
        int32_t v = edges[i].v;
        double w = edges[i].w;
        g->adj[cur[u]++] = (AdjItem){v, w};
        g->adj[cur[v]++] = (AdjItem){u, w};
    }
    glorp_free(deg);
    glorp_free(cur);
    return g;
}

void lap_matvec(const LapGraph *g, const double *x, double *y) {
    const int32_t n = g->n;
    for (int32_t u = 0; u < n; ++u) {
        double sum = g->diag[u] * x[u];
        const int32_t end = g->head[u + 1];
        for (int32_t ei = g->head[u]; ei < end; ++ei) {
            sum -= g->adj[ei].w * x[g->adj[ei].to];
        }
        // Small ridge 1e-10 ensures strict positive definiteness even on constant modes
        y[u] = sum + 1e-10 * x[u];
    }
}

double lap_quad_form(const LapGraph *g, const double *x) {
    double total = 0.0;
    const int32_t m = g->m;
    for (int32_t i = 0; i < m; ++i) {
        double d = x[g->edges[i].u] - x[g->edges[i].v];
        total += g->edges[i].w * d * d;
    }
    return total;
}

void project_zero_mean(int32_t n, double *x) {
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        acc = wasm_f64x2_add(acc, wasm_v128_load(&x[i]));
    }
    double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    for (; i < n; ++i) sum += x[i];
    double mean = sum / (double)n;
    v128_t vmean = wasm_f64x2_splat(mean);
    i = 0;
    for (; i + 1 < n; i += 2) {
        wasm_v128_store(&x[i], wasm_f64x2_sub(wasm_v128_load(&x[i]), vmean));
    }
    for (; i < n; ++i) x[i] -= mean;
}
