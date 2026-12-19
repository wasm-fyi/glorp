#include "rcpsp.h"
#include "glorp_shim.h"

static void add_edge(RCPSPInstance *inst, int u, int v) {
    for (int i = 0; i < inst->succ_cnt[u]; ++i) {
        if (inst->succs[u][i] == v) return;
    }
    if (inst->succ_cnt[u] < MAX_DEG && inst->pred_cnt[v] < MAX_DEG) {
        inst->succs[u][inst->succ_cnt[u]++] = v;
        inst->preds[v][inst->pred_cnt[v]++] = u;
    }
}

void gen_rcpsp_instance(RCPSPInstance *inst, int kind, uint64_t seed) {
    uint64_t rng = seed;
    int n_jobs = 16;
    int cap_base = 10;
    switch (kind) {
        case 0: n_jobs = 18; cap_base = 10; break;
        case 1: n_jobs = 32; cap_base = 12; break;
        case 2: n_jobs = 46; cap_base = 11; break;
        default: n_jobs = 60; cap_base = 14; break;
    }

    inst->n_jobs = n_jobs;
    for (int r = 0; r < NUM_RES; ++r) {
        inst->cap[r] = cap_base + (int)(glorp_splitmix64(&rng) % 5u);
    }
    for (int i = 0; i < n_jobs; ++i) {
        inst->pred_cnt[i] = 0;
        inst->succ_cnt[i] = 0;
    }

    // Source job 0 and sink job n_jobs - 1 are dummy milestones (duration 0, 0 demands)
    inst->dur[0] = 0;
    inst->dur[n_jobs - 1] = 0;
    for (int r = 0; r < NUM_RES; ++r) {
        inst->req[0][r] = 0;
        inst->req[n_jobs - 1][r] = 0;
    }

    int sum_dur = 0;
    for (int i = 1; i < n_jobs - 1; ++i) {
        inst->dur[i] = 2 + (int)(glorp_splitmix64(&rng) % 7u);
        sum_dur += inst->dur[i];
        for (int r = 0; r < NUM_RES; ++r) {
            if ((glorp_splitmix64(&rng) % 4u) == 0u) {
                inst->req[i][r] = 0;
            } else {
                int max_d = inst->cap[r] / 2;
                if (max_d < 1) max_d = 1;
                inst->req[i][r] = 1 + (int)(glorp_splitmix64(&rng) % (uint64_t)max_d);
            }
        }
    }
    inst->horizon = sum_dur + 8;

    // Build layered precedence DAG (already in topological index order 0 .. n_jobs-1)
    int width = 4;
    for (int i = 1; i < n_jobs - 1; ++i) {
        if (i <= width) {
            add_edge(inst, 0, i);
        } else {
            int p1 = i - width + (int)(glorp_splitmix64(&rng) % (uint64_t)(width - 1));
            if (p1 < 1) p1 = 1;
            if (p1 >= i) p1 = i - 1;
            add_edge(inst, p1, i);
            if ((glorp_splitmix64(&rng) & 1u) == 0u && i > width + 1) {
                int p2 = 1 + (int)(glorp_splitmix64(&rng) % (uint64_t)(i - 1));
                add_edge(inst, p2, i);
            }
        }
    }
    for (int i = 1; i < n_jobs - 1; ++i) {
        if (inst->succ_cnt[i] == 0) {
            add_edge(inst, i, n_jobs - 1);
        }
    }
}
