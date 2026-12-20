#include "glorp_shim.h"
#include "xxhash.h"
#include "graph.h"
#include "lpa.h"

static inline uint64_t hash_u64(uint64_t seed, uint64_t v) {
    return XXH64(&v, sizeof(v), seed);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t digest = 0x517cc1b727220a95ULL;

    // 1. 512-node 16-community stochastic block network
    WeightedGraph *g1 = graph_build_sbm(512, 16, 7, 0x1F2E3D4C5A6B7C8DULL);
    LpaResult r1 = run_cordasco_gargano_lpa(g1, 64, 0xA5A5F00D11223344ULL);
    if (r1.modularity < 0.35 || r1.num_communities < 2) {
        return 0xDEAD0001ULL;
    }

    // 2. 384-node 8-community heterogeneous degree network
    WeightedGraph *g2 = graph_build_heterogeneous(384, 8, 0x9E3779B97F4A7C15ULL);
    LpaResult r2 = run_cordasco_gargano_lpa(g2, 64, 0xCAFEBABE13370001ULL);
    if (r2.modularity < 0.30 || r2.num_communities < 2) {
        return 0xDEAD0002ULL;
    }

    // 3. 256-node 8-community dense block network
    WeightedGraph *g3 = graph_build_sbm(256, 8, 6, 0x5566778899AABBCCULL);
    LpaResult r3 = run_cordasco_gargano_lpa(g3, 64, 0x123456789ABCDEF0ULL);
    if (r3.modularity < 0.35 || r3.num_communities < 2) {
        return 0xDEAD0003ULL;
    }

    const WeightedGraph *gs[3] = {g1, g2, g3};
    const LpaResult rs[3] = {r1, r2, r3};
    for (int i = 0; i < 3; i++) {
        digest = hash_u64(digest, rs[i].num_communities);
        digest = hash_u64(digest, rs[i].iterations);
        digest = hash_u64(digest, rs[i].total_updates);
        uint64_t q_quant = (uint64_t)(rs[i].modularity * 100000000.0 + 0.5);
        digest = hash_u64(digest, q_quant);
        digest = XXH64(rs[i].labels, gs[i]->n * sizeof(uint32_t), digest);
    }

    return digest;
}
