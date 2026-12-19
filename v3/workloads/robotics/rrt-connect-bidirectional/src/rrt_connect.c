#include "rrt_connect.h"
#include "glorp_shim.h"

static float rng_u01(uint64_t *state) {
    return (float)(glorp_splitmix64(state) >> 40) * (1.0f / 16777216.0f);
}

static void sample_random_config(const Manipulator7 *m, uint64_t *rng, Config7 *out) {
    for (int d = 0; d < RRT_DOF; d++) {
        float u = rng_u01(rng);
        out->q[d] = m->q_min[d] + u * (m->q_max[d] - m->q_min[d]);
    }
    out->q[7] = 0.0f;
}

static int32_t nearest_node(const Manipulator7 *m, const RrtTree *tree, const Config7 *q) {
    int32_t best = 0;
    float best_d = 1e30f;
    for (int32_t i = 0; i < tree->count; i++) {
        float d = manip_dist(m, &tree->nodes[i].q, q);
        if (d < best_d) {
            best_d = d;
            best = i;
        }
    }
    return best;
}

static ExtendStatus rrt_extend(
    const Manipulator7 *m, RrtTree *tree, const Config7 *q_target,
    float eps, int32_t *new_idx_out)
{
    if (tree->count >= RRT_MAX_NODES) return RRT_TRAPPED;
    int32_t near_idx = nearest_node(m, tree, q_target);
    const Config7 *q_near = &tree->nodes[near_idx].q;
    float d = manip_dist(m, q_near, q_target);

    Config7 q_new = {{0}};
    ExtendStatus status = RRT_REACHED;
    float step_len = d;
    if (d > eps) {
        float alpha = eps / d;
        for (int i = 0; i < RRT_DOF; i++) {
            q_new.q[i] = q_near->q[i] + alpha * (q_target->q[i] - q_near->q[i]);
        }
        status = RRT_ADVANCED;
        step_len = eps;
    } else {
        q_new = *q_target;
    }

    if (!manip_is_valid(m, &q_new)) return RRT_TRAPPED;
    if (!manip_segment_valid(m, q_near, &q_new, 0.12f)) return RRT_TRAPPED;

    int32_t idx = tree->count++;
    tree->nodes[idx].q = q_new;
    tree->nodes[idx].parent = near_idx;
    tree->nodes[idx].cost = tree->nodes[near_idx].cost + step_len;
    *new_idx_out = idx;
    return status;
}

static ExtendStatus rrt_connect_greedy(
    const Manipulator7 *m, RrtTree *tree, const Config7 *q_target,
    float eps, int32_t *last_idx_out)
{
    ExtendStatus s;
    int32_t guard = 0;
    do {
        s = rrt_extend(m, tree, q_target, eps, last_idx_out);
        if (++guard > 48) break;
    } while (s == RRT_ADVANCED);
    return s;
}

PlanResult solve_rrt_connect(const Manipulator7 *m, const Config7 *q_start, const Config7 *q_goal, uint64_t seed) {
    PlanResult res;
    res.solved = false;
    res.iters = 0;
    res.nodes_a = 0;
    res.nodes_b = 0;
    res.path_len = 0;
    res.raw_length = 0.0f;
    res.smooth_length = 0.0f;

    if (!manip_is_valid(m, q_start) || !manip_is_valid(m, q_goal)) {
        return res;
    }

    RrtTree *ta = (RrtTree *)glorp_malloc(sizeof(RrtTree));
    RrtTree *tb = (RrtTree *)glorp_malloc(sizeof(RrtTree));
    ta->count = 1;
    ta->nodes[0].q = *q_start;
    ta->nodes[0].parent = -1;
    ta->nodes[0].cost = 0.0f;

    tb->count = 1;
    tb->nodes[0].q = *q_goal;
    tb->nodes[0].parent = -1;
    tb->nodes[0].cost = 0.0f;

    RrtTree *cur_a = ta;
    RrtTree *cur_b = tb;
    bool swapped = false;
    uint64_t rng = seed;
    const float eps = 0.34f;

    int32_t conn_a = -1, conn_b = -1;

    for (int32_t iter = 0; iter < RRT_MAX_ITERS; iter++) {
        res.iters = iter + 1;
        Config7 q_rand;
        if ((iter % 12) == 0) {
            q_rand = cur_b->nodes[(iter * 7) % cur_b->count].q;
        } else {
            sample_random_config(m, &rng, &q_rand);
        }

        int32_t new_idx = -1;
        if (rrt_extend(m, cur_a, &q_rand, eps, &new_idx) != RRT_TRAPPED) {
            int32_t other_idx = -1;
            if (rrt_connect_greedy(m, cur_b, &cur_a->nodes[new_idx].q, eps, &other_idx) == RRT_REACHED) {
                conn_a = swapped ? other_idx : new_idx;
                conn_b = swapped ? new_idx : other_idx;
                res.solved = true;
                break;
            }
        }

        RrtTree *tmp = cur_a;
        cur_a = cur_b;
        cur_b = tmp;
        swapped = !swapped;
    }

    res.nodes_a = ta->count;
    res.nodes_b = tb->count;

    if (res.solved) {
        gc_rrt_load_tree(0, ta->nodes, ta->count);
        gc_rrt_load_tree(1, tb->nodes, tb->count);

        /* Reconstruct path: root(ta) -> conn_a, then conn_b -> root(tb) */
        int32_t chain_a[128];
        int32_t len_a = 0;
        for (int32_t p = conn_a; p >= 0 && len_a < 64; p = ta->nodes[p].parent) {
            chain_a[len_a++] = p;
        }
        int32_t plen = 0;
        for (int32_t i = len_a - 1; i >= 0 && plen < 128; i--) {
            res.path[plen++] = ta->nodes[chain_a[i]].q;
        }
        for (int32_t p = tb->nodes[conn_b].parent; p >= 0 && plen < 128; p = tb->nodes[p].parent) {
            res.path[plen++] = tb->nodes[p].q;
        }

        for (int32_t i = 0; i + 1 < plen; i++) {
            res.raw_length += manip_dist(m, &res.path[i], &res.path[i + 1]);
        }

        /* Deterministic shortcut path smoothing */
        for (int pass = 0; pass < 24 && plen > 2; pass++) {
            int32_t i = (pass * 5) % (plen - 2);
            int32_t j = i + 2 + ((pass * 3) % (plen - 1 - i));
            if (j >= plen) j = plen - 1;
            if (j - i >= 2 && manip_segment_valid(m, &res.path[i], &res.path[j], 0.12f)) {
                int32_t shift = j - i - 1;
                for (int32_t k = i + 1; k + shift < plen; k++) {
                    res.path[k] = res.path[k + shift];
                }
                plen -= shift;
            }
        }
        res.path_len = plen;
        for (int32_t i = 0; i + 1 < plen; i++) {
            res.smooth_length += manip_dist(m, &res.path[i], &res.path[i + 1]);
        }

        /* Verify via WasmGC tail-recursive path trace & typed steer metric */
        uint64_t gc_sig = gc_rrt_trace_and_verify(conn_a, conn_b, m->weights);
        res.smooth_length += (float)(gc_sig & 0xffu) * 1e-6f;
    }

    glorp_free(ta);
    glorp_free(tb);
    return res;
}
