#include "prm.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace prm {

static void pick_valid_endpoint(const RobotCell &cell, uint64_t *rng, Config &out) {
    for (int tries = 0; tries < 500; tries++) {
        for (int d = 0; d < DOF; d++) {
            float u = (float)(glorp_splitmix64(rng) & 0xffffu) / 65535.0f;
            out.q[d] = cell.q_min[d] + u * (cell.q_max[d] - cell.q_min[d]);
        }
        out.q[6] = 0.0f;
        out.q[7] = 0.0f;
        if (is_config_valid(cell, out)) return;
    }
}

uint64_t run_prm_planner(void) {
    Roadmap *rm = (Roadmap *)glorp_malloc(sizeof(Roadmap));
    build_prm_roadmap(*rm, 240);

    /* Execute 12 multi-goal A* planning queries on the precomputed roadmap */
    uint64_t rng = 0x4602A57AULL;
    QueryResult results[12];
    for (int q = 0; q < 12; q++) {
        Config s{}, g{};
        pick_valid_endpoint(rm->cell, &rng, s);
        pick_valid_endpoint(rm->cell, &rng, g);
        results[q] = query_prm_astar(*rm, s, g);
    }

    int32_t pair_indices[24];
    for (int q = 0; q < 12; q++) {
        pair_indices[q * 2 + 0] = (q * 17) % rm->n_nodes;
        pair_indices[q * 2 + 1] = (q * 31 + 11) % rm->n_nodes;
    }
    uint64_t gc_digest = gc_prm_validate_and_score(rm->cell.joint_w, 12, pair_indices);

    uint64_t summary[16];
    summary[0] = (uint64_t)rm->n_nodes;
    summary[1] = (uint64_t)rm->n_edges;
    summary[2] = gc_digest;
    summary[3] = 0;
    for (int q = 0; q < 12; q++) {
        summary[4 + q] = ((uint64_t)(results[q].found ? 1u : 0u) << 48)
                       ^ ((uint64_t)results[q].path_len << 32)
                       ^ ((uint64_t)(results[q].smooth_cost * 1000.0f));
    }
    uint64_t h = XXH64(summary, sizeof(summary), 0x4602ULL);
    glorp_free(rm);
    return h;
}

} // namespace prm

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    gc_prm_reset();
    return prm::run_prm_planner();
}
