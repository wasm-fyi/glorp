#include "graph.h"
#include "glorp_shim.h"

typedef struct {
    uint32_t u;
    uint32_t v;
    uint32_t w;
} RawEdge;

static void add_undir(RawEdge *buf, uint32_t *ec, uint32_t max_e, uint32_t u, uint32_t v, uint32_t w) {
    if (u == v || w == 0 || *ec + 2 > max_e) return;
    buf[(*ec)++] = (RawEdge){u, v, w};
    buf[(*ec)++] = (RawEdge){v, u, w};
}

static WeightedGraph *finalize_csr(uint32_t n, RawEdge *edges, uint32_t ec) {
    WeightedGraph *g = (WeightedGraph *)glorp_malloc(sizeof(WeightedGraph));
    g->n = n;
    g->m_dir = ec;
    g->row_ptr = (uint32_t *)glorp_calloc(n + 1, sizeof(uint32_t));
    g->col_idx = (uint32_t *)glorp_malloc(ec * sizeof(uint32_t));
    g->edge_w = (uint32_t *)glorp_malloc(ec * sizeof(uint32_t));
    g->strength = (uint64_t *)glorp_calloc(n, sizeof(uint64_t));
    g->total_weight_2m = 0;

    for (uint32_t i = 0; i < ec; i++) {
        g->row_ptr[edges[i].u + 1]++;
    }
    for (uint32_t i = 0; i < n; i++) {
        g->row_ptr[i + 1] += g->row_ptr[i];
    }

    uint32_t *pos = (uint32_t *)glorp_malloc(n * sizeof(uint32_t));
    for (uint32_t i = 0; i < n; i++) pos[i] = g->row_ptr[i];

    for (uint32_t i = 0; i < ec; i++) {
        uint32_t u = edges[i].u;
        uint32_t dst = pos[u]++;
        g->col_idx[dst] = edges[i].v;
        g->edge_w[dst] = edges[i].w;
        g->strength[u] += edges[i].w;
        g->total_weight_2m += edges[i].w;
    }
    return g;
}

WeightedGraph *graph_build_sbm(uint32_t n, uint32_t clusters, uint32_t intra_deg, uint64_t seed) {
    uint64_t rng = seed;
    uint32_t max_e = n * (intra_deg + 4) * 2;
    RawEdge *edges = (RawEdge *)glorp_malloc(max_e * sizeof(RawEdge));
    uint32_t ec = 0;
    uint32_t per = n / clusters;

    for (uint32_t u = 0; u < n; u++) {
        uint32_t c = u / per;
        if (c >= clusters) c = clusters - 1;
        uint32_t start = c * per;
        uint32_t end = (c + 1 == clusters) ? n : (c + 1) * per;
        uint32_t span = end - start;

        // Ring backbone inside cluster so every cluster is internally cohesive
        uint32_t next_u = start + ((u - start + 1) % span);
        add_undir(edges, &ec, max_e, u, next_u, 4);

        for (uint32_t k = 0; k < intra_deg; k++) {
            uint32_t v = start + (uint32_t)(glorp_splitmix64(&rng) % span);
            uint32_t w = 2 + (uint32_t)(glorp_splitmix64(&rng) & 3u);
            add_undir(edges, &ec, max_e, u, v, w);
        }

        // Sparse noisy bridges between clusters
        if ((u % 6) == 0) {
            uint32_t v = (uint32_t)(glorp_splitmix64(&rng) % n);
            add_undir(edges, &ec, max_e, u, v, 1);
        }
    }
    return finalize_csr(n, edges, ec);
}

WeightedGraph *graph_build_heterogeneous(uint32_t n, uint32_t clusters, uint64_t seed) {
    uint64_t rng = seed;
    uint32_t max_e = n * 24;
    RawEdge *edges = (RawEdge *)glorp_malloc(max_e * sizeof(RawEdge));
    uint32_t ec = 0;
    uint32_t per = n / clusters;

    for (uint32_t u = 0; u < n; u++) {
        uint32_t c = u / per;
        if (c >= clusters) c = clusters - 1;
        uint32_t start = c * per;
        uint32_t end = (c + 1 == clusters) ? n : (c + 1) * per;
        uint32_t span = end - start;

        // Hub nodes have higher degree inside their cluster
        uint32_t deg = ((u - start) < 4) ? 14 : 6;
        for (uint32_t k = 0; k < deg; k++) {
            uint32_t v = start + (uint32_t)(glorp_splitmix64(&rng) % span);
            uint32_t w = 2 + (uint32_t)(glorp_splitmix64(&rng) % 5);
            add_undir(edges, &ec, max_e, u, v, w);
        }
        if ((u % 5) == 0) {
            uint32_t peer_c = (c + 1 + (uint32_t)(glorp_splitmix64(&rng) % (clusters - 1))) % clusters;
            uint32_t pstart = peer_c * per;
            uint32_t pend = (peer_c + 1 == clusters) ? n : (peer_c + 1) * per;
            uint32_t v = pstart + (uint32_t)(glorp_splitmix64(&rng) % (pend - pstart));
            add_undir(edges, &ec, max_e, u, v, 1);
        }
    }
    return finalize_csr(n, edges, ec);
}
