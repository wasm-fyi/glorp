#include "cfg.h"

static uint64_t hash_dom_result(const CfgGraph *g, const DomResult *res, uint64_t h) {
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)g->n);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)g->m);
    h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)res->dfs_count);
    h = glorp_fnv1a64_u64(h, res->df_hash);
    for (int32_t i = 0; i < g->n; i++) {
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)res->idom[i]);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)res->semi[i]);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)res->tin[i]);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)res->tout[i]);
        h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)res->df_count[i]);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    /* Phase 1: Medium CFGs cross-checked against Cooper-Harvey-Kennedy iterative solver */
    static const int32_t verify_sizes[6] = { 64, 96, 128, 160, 192, 256 };
    for (int32_t k = 0; k < 6; k++) {
        int32_t mode = k % 3;
        uint64_t seed = 0x123456789abcdef0ULL ^ ((uint64_t)(k + 1) * 0x9e3779b97f4a7c15ULL);
        CfgGraph *g = cfg_generate_synthetic(verify_sizes[k], mode, seed);
        DomResult *res = dom_result_alloc(g->n);
        lengauer_tarjan_solve(g, res);
        verify_against_iterative_chk(g, res);
        compute_dom_tree_and_df(g, res);
        h = hash_dom_result(g, res, h);
    }

    /* Phase 2: Large synthetic CFGs (1024..4096 nodes) exercising O(E alpha(V)) solver */
    static const int32_t large_sizes[4] = { 1024, 1536, 2048, 4096 };
    for (int32_t k = 0; k < 4; k++) {
        glorp_heap_reset();
        int32_t mode = k % 3;
        uint64_t seed = 0xfedcba9876543210ULL ^ ((uint64_t)(k + 7) * 0xbf58476d1ce4e5b9ULL);
        CfgGraph *g = cfg_generate_synthetic(large_sizes[k], mode, seed);
        DomResult *res = dom_result_alloc(g->n);
        lengauer_tarjan_solve(g, res);
        compute_dom_tree_and_df(g, res);
        h = hash_dom_result(g, res, h);
    }

    return h;
}
