#include <stdint.h>
#include "glorp_shim.h"
#include "xxhash.h"
#include "csr_graph.hpp"
#include "node2vec.hpp"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    CsrGraph *sbm = gen_sbm_graph(256, 4, 0xA1B2C3D4E5F60718ULL);
    CsrGraph *ba = gen_ba_graph(320, 4, 0x1122334455667788ULL);
    CsrGraph *ws = gen_watts_strogatz_graph(240, 4, 180, 0x99AABBCCDDEEFF01ULL);

    const CsrGraph *graphs[3] = {sbm, ba, ws};
    const Node2VecParams regimes[3] = {
        {0.5f, 2.0f, 3, 24, 3, 16}, /* BFS-like local neighborhood */
        {2.0f, 0.5f, 3, 24, 3, 16}, /* DFS-like structural exploration */
        {1.0f, 1.0f, 3, 24, 3, 16}, /* Unbiased baseline */
    };

    uint64_t acc = 0x6E32765F62656E63ULL;
    for (uint32_t gi = 0; gi < 3; gi++) {
        for (uint32_t ri = 0; ri < 3; ri++) {
            WalkStats st = run_node2vec_regime(
                graphs[gi],
                regimes[ri],
                0xDEADBEEFCAFE0000ULL ^ (uint64_t(gi) << 16) ^ uint64_t(ri)
            );
            acc = XXH64(&st, sizeof(st), acc ^ (uint64_t(gi) * 7ULL + uint64_t(ri)));
        }
    }

    return acc;
}
