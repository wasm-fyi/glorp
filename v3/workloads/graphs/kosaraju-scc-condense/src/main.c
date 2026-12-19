#include "kosaraju.h"
#include "glorp_shim.h"
#include <stdlib.h>

static uint32_t rng_next(uint64_t *s) {
    return (uint32_t)(glorp_splitmix64(s) >> 16);
}

static DualCsrGraph gen_clique_chain(uint64_t seed, uint32_t num_cliques, uint32_t k) {
    uint32_t n = num_cliques * k;
    uint32_t max_m = num_cliques * k * 4 + num_cliques * 4;
    DirEdge *edges = (DirEdge *)malloc((size_t)max_m * sizeof(DirEdge));
    uint32_t m = 0;

    for (uint32_t c = 0; c < num_cliques; c++) {
        uint32_t base = c * k;
        for (uint32_t i = 0; i < k; i++) {
            uint32_t u = base + i;
            uint32_t v = base + ((i + 1) % k);
            edges[m++] = (DirEdge){u, v};
            uint32_t chord = base + ((i + 3 + (rng_next(&seed) % (k > 3 ? k - 3 : 1))) % k);
            edges[m++] = (DirEdge){u, chord};
        }
        if (c + 1 < num_cliques) {
            for (uint32_t b = 0; b < 3; b++) {
                uint32_t u = base + (rng_next(&seed) % k);
                uint32_t v = (c + 1) * k + (rng_next(&seed) % k);
                edges[m++] = (DirEdge){u, v};
            }
        }
        if (c + 2 < num_cliques && (c & 1)) {
            edges[m++] = (DirEdge){base, (c + 2) * k};
        }
    }
    DualCsrGraph g = build_dual_csr(n, edges, m);
    free(edges);
    return g;
}

static DualCsrGraph gen_sparse_digraph(uint64_t seed, uint32_t n, uint32_t m) {
    DirEdge *edges = (DirEdge *)malloc((size_t)m * sizeof(DirEdge));
    for (uint32_t i = 0; i < m; i++) {
        uint32_t u = rng_next(&seed) % n;
        uint32_t v = rng_next(&seed) % n;
        edges[i] = (DirEdge){u, v};
    }
    DualCsrGraph g = build_dual_csr(n, edges, m);
    free(edges);
    return g;
}

uint64_t benchmark(void) {
    uint64_t h = glorp_fnv1a64_init();

    for (uint32_t round = 0; round < 3; round++) {
        glorp_heap_reset();
        uint64_t seed = 0x4b4f534152414a55ULL ^ ((uint64_t)round * 0x9e3779b97f4a7c15ULL);

        DualCsrGraph g1 = gen_clique_chain(seed, 28, 18);
        KosarajuReport r1 = run_kosaraju_condense(&g1);
        h = glorp_fnv1a64_u64(h, r1.num_sccs);
        h = glorp_fnv1a64_u64(h, r1.cond_edges);
        h = glorp_fnv1a64_u64(h, r1.max_scc_size);
        h = glorp_fnv1a64_u64(h, r1.longest_dag_chain);
        h = glorp_fnv1a64_u64(h, r1.reach_checksum);
        h = glorp_fnv1a64_u64(h, r1.digest);

        DualCsrGraph g2 = gen_sparse_digraph(seed + 11, 700, 1400);
        KosarajuReport r2 = run_kosaraju_condense(&g2);
        h = glorp_fnv1a64_u64(h, r2.num_sccs);
        h = glorp_fnv1a64_u64(h, r2.cond_edges);
        h = glorp_fnv1a64_u64(h, r2.longest_dag_chain);
        h = glorp_fnv1a64_u64(h, r2.digest);

        DualCsrGraph g3 = gen_sparse_digraph(seed + 29, 700, 2800);
        KosarajuReport r3 = run_kosaraju_condense(&g3);
        h = glorp_fnv1a64_u64(h, r3.num_sccs);
        h = glorp_fnv1a64_u64(h, r3.cond_edges);
        h = glorp_fnv1a64_u64(h, r3.max_scc_size);
        h = glorp_fnv1a64_u64(h, r3.digest);
    }

    return h;
}
