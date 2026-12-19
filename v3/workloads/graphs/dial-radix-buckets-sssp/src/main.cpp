#include "sssp.hpp"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    CorpusEntry corpus[8];
    uint32_t count = build_sssp_corpus(corpus, 8);
    uint64_t total_hash = glorp_fnv1a64_init();

    for (uint32_t idx = 0; idx < count; ++idx) {
        const CsrGraph& g = corpus[idx].graph;
        SsspResult radix_res = solve_radix_heap_sssp(g);
        uint64_t radix_digest = verify_and_digest_sssp(g, radix_res, 0x9e3779b97f4a7c15ULL + idx);

        total_hash = glorp_fnv1a64_u64(total_hash, radix_digest);
        total_hash = glorp_fnv1a64_u64(total_hash, radix_res.redistributions);

        if (corpus[idx].run_dial) {
            SsspResult dial_res = solve_dial_sssp(g);
            for (uint32_t v = 0; v < g.n; ++v) {
                if (dial_res.dist[v] != radix_res.dist[v]) {
                    __builtin_trap();
                }
            }
            uint64_t dial_digest = verify_and_digest_sssp(g, dial_res, 0x9e3779b97f4a7c15ULL + idx);
            total_hash = glorp_fnv1a64_u64(total_hash, dial_digest);
        }
    }

    return total_hash;
}
