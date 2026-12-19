#include "gtr_model.hpp"
#include "phylo_tree.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    GtrParams true_params = {
        {0.28, 0.21, 0.22, 0.29},
        {1.15, 3.80, 0.90, 0.75, 4.40, 1.00},
        0.72
    };
    GtrGammaModel true_model;
    build_gtr_gamma_model(true_params, true_model);

    PhyloWorkspace* ws = create_phylo_workspace(0x51A7F00D99887766ULL, true_model);

    // Evaluate under initial hypothesis model (slightly perturbed alpha & rates)
    GtrParams test_params = {
        {0.26, 0.23, 0.21, 0.30},
        {1.05, 3.40, 0.95, 0.80, 4.10, 1.00},
        0.85
    };
    GtrGammaModel test_model;
    build_gtr_gamma_model(test_params, test_model);

    PruneSummary init_sum = felsenstein_log_likelihood(ws, test_model);
    double opt_ll = optimize_branches_and_nni(ws, test_model, 1);
    PruneSummary final_sum = felsenstein_log_likelihood(ws, test_model);

    XXH64_state_t* xxh = XXH64_createState();
    XXH64_reset(xxh, 0xCAFEBABE12345678ULL);

    auto quantize_ll = [](double v) -> int64_t {
        return (int64_t)(v * 1000.0);
    };
    int64_t vals[3] = {
        quantize_ll(init_sum.log_likelihood),
        quantize_ll(opt_ll),
        quantize_ll(final_sum.log_likelihood)
    };
    XXH64_update(xxh, vals, sizeof(vals));
    uint32_t meta_counts[4] = {
        init_sum.rescale_events,
        final_sum.rescale_events,
        (uint32_t)init_sum.clamped_site_score,
        (uint32_t)final_sum.clamped_site_score
    };
    XXH64_update(xxh, meta_counts, sizeof(meta_counts));

    for (int i = 0; i < NUM_NODES; ++i) {
        int32_t br_q = (int32_t)(ws->nodes[i].branch * 100000.0);
        int32_t topo[3] = { ws->nodes[i].left, ws->nodes[i].right, br_q };
        XXH64_update(xxh, topo, sizeof(topo));
    }

    uint64_t digest = XXH64_digest(xxh);
    XXH64_freeState(xxh);
    return digest;
}
