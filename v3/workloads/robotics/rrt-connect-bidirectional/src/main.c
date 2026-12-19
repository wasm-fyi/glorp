#include "rrt_connect.h"
#include "glorp_shim.h"
#include "xxhash.h"

static void find_valid_pose(const Manipulator7 *m, uint64_t *rng, Config7 *out) {
    for (int tries = 0; tries < 800; tries++) {
        for (int d = 0; d < RRT_DOF; d++) {
            float u = (float)(glorp_splitmix64(rng) & 0xffffu) / 65535.0f;
            out->q[d] = m->q_min[d] + u * (m->q_max[d] - m->q_min[d]);
        }
        out->q[7] = 0.0f;
        if (manip_is_valid(m, out)) return;
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    gc_rrt_reset();

    Manipulator7 manip;
    manip_init_narrow_cell(&manip);

    /* Four diverse 7-DOF narrow-passage start->goal queries */
    const Config7 starts[4] = {
        {{-0.25f,  0.65f,  0.10f,  0.55f,  0.15f,  0.30f,  0.0f, 0.0f}},
        {{ 1.25f,  0.45f, -0.30f,  0.85f, -0.25f,  0.40f,  0.2f, 0.0f}},
        {{-1.65f,  0.55f,  0.25f,  0.70f,  0.40f, -0.35f, -0.4f, 0.0f}},
        {{ 0.35f,  0.90f,  0.20f, -0.60f,  0.10f,  0.45f,  0.3f, 0.0f}}
    };
    const Config7 goals[4] = {
        {{ 0.30f,  0.85f, -0.25f,  0.45f, -0.35f, -0.20f,  0.5f, 0.0f}},
        {{-1.30f,  0.60f,  0.35f,  0.55f,  0.25f, -0.30f, -0.2f, 0.0f}},
        {{ 1.40f,  0.50f, -0.15f,  0.90f, -0.30f,  0.25f,  0.1f, 0.0f}},
        {{-0.40f,  0.55f, -0.20f,  0.75f, -0.15f,  0.20f, -0.3f, 0.0f}}
    };

    uint64_t rng = 0x4603C0DEULL;
    uint64_t h = 0x4603ULL;

    for (int q = 0; q < 4; q++) {
        Config7 s = starts[q];
        Config7 g = goals[q];
        if (!manip_is_valid(&manip, &s)) find_valid_pose(&manip, &rng, &s);
        if (!manip_is_valid(&manip, &g)) find_valid_pose(&manip, &rng, &g);

        PlanResult pr = solve_rrt_connect(&manip, &s, &g, 0x46030000ULL + (uint64_t)q * 7919ULL);
        uint64_t meta[4] = {
            (uint64_t)pr.solved,
            ((uint64_t)pr.iters << 32) | (uint64_t)pr.path_len,
            ((uint64_t)pr.nodes_a << 32) | (uint64_t)pr.nodes_b,
            (uint64_t)(pr.smooth_length * 10000.0f)
        };
        h = XXH64(meta, sizeof(meta), h);
        if (pr.solved && pr.path_len > 0) {
            h = XXH64(pr.path, (size_t)pr.path_len * sizeof(Config7), h);
        }
    }
    return h;
}
