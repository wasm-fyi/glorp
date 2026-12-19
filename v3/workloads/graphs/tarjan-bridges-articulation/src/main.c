#include "tarjan.h"
#include "glorp_shim.h"

static UndirectedGraph *make_cactus_bridges(int32_t cycles, int32_t cyc_len, uint64_t seed) {
    int32_t n = cycles * cyc_len;
    int32_t max_m = n * 2 + cycles * 2;
    UEdge *edges = (UEdge *)glorp_malloc((size_t)max_m * sizeof(UEdge));
    int32_t m = 0;
    uint64_t rng = seed;
    for (int32_t c = 0; c < cycles; ++c) {
        int32_t base = c * cyc_len;
        for (int32_t i = 0; i < cyc_len; ++i) {
            edges[m++] = (UEdge){base + i, base + ((i + 1) % cyc_len)};
        }
        // Add one chord inside even cycles
        if ((c & 1) == 0 && cyc_len >= 5) {
            edges[m++] = (UEdge){base, base + cyc_len / 2};
        }
        // Bridge to next cycle (leave one gap to test multiple components)
        if (c + 1 < cycles && (c % 5) != 4) {
            int32_t u = base + (int32_t)(glorp_splitmix64(&rng) % (uint64_t)cyc_len);
            int32_t v = (c + 1) * cyc_len;
            edges[m++] = (UEdge){u, v};
        }
    }
    return build_undirected_graph(n, edges, m);
}

static UndirectedGraph *make_multiedge_barbells(int32_t clusters, int32_t sz, uint64_t seed) {
    int32_t n = clusters * sz;
    int32_t max_m = clusters * sz * sz;
    UEdge *edges = (UEdge *)glorp_malloc((size_t)max_m * sizeof(UEdge));
    int32_t m = 0;
    uint64_t rng = seed;
    for (int32_t cl = 0; cl < clusters; ++cl) {
        int32_t base = cl * sz;
        for (int32_t i = 0; i < sz; ++i) {
            edges[m++] = (UEdge){base + i, base + ((i + 1) % sz)};
            if (i + 2 < sz && (glorp_splitmix64(&rng) & 1ULL)) {
                edges[m++] = (UEdge){base + i, base + i + 2};
            }
        }
        if (cl + 1 < clusters) {
            int32_t u = base + sz - 1;
            int32_t v = (cl + 1) * sz;
            edges[m++] = (UEdge){u, v};
            // Double bridge on every 3rd link -> NOT a bridge!
            if ((cl % 3) == 1) {
                edges[m++] = (UEdge){u, v};
            }
        }
    }
    return build_undirected_graph(n, edges, m);
}

static UndirectedGraph *make_sparse_random(int32_t n, int32_t m_target, uint64_t seed) {
    UEdge *edges = (UEdge *)glorp_malloc((size_t)m_target * sizeof(UEdge));
    int32_t m = 0;
    uint64_t rng = seed;
    while (m < m_target) {
        int32_t u = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        int32_t v = (int32_t)(glorp_splitmix64(&rng) % (uint64_t)n);
        if (tarjan_guard_edge(u, v, n) == 0) {
            edges[m++] = (UEdge){u, v};
        }
    }
    return build_undirected_graph(n, edges, m);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    // Exercise try_table exception guard on synthetic loop & OOB edge probes
    int32_t guard_chk = tarjan_guard_edge(3, 3, 10) + tarjan_guard_edge(-1, 2, 10);
    h = glorp_fnv1a64_u64(h, (uint64_t)guard_chk);

    TarjanResult r1 = run_tarjan_bridges_art(make_cactus_bridges(24, 6, 0x1122334455667788ULL));
    h = glorp_fnv1a64_u64(h, r1.digest);

    TarjanResult r2 = run_tarjan_bridges_art(make_multiedge_barbells(18, 9, 0x99aabbccddeeff00ULL));
    h = glorp_fnv1a64_u64(h, r2.digest);

    TarjanResult r3 = run_tarjan_bridges_art(make_sparse_random(280, 420, 0xdeadbeefcafebabeULL));
    h = glorp_fnv1a64_u64(h, r3.digest);

    return h;
}
