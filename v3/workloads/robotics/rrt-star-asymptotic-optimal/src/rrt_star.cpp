#include "rrt_star.hpp"
#include "glorp_shim.h"

namespace rrtstar {

void init_warehouse_env(Env4D &env) {
    env.b_min[0] = 0.0f;  env.b_max[0] = 10.0f;
    env.b_min[1] = 0.0f;  env.b_max[1] = 10.0f;
    env.b_min[2] = 0.2f;  env.b_max[2] = 4.2f;
    env.b_min[3] = -3.1415926f; env.b_max[3] = 3.1415926f;
    env.agent_rad = 0.28f;

    /* Cluttered warehouse racks & narrow aisle baffles */
    env.n_obs = 8;
    env.obs[0] = {{2.2f, 0.0f, 0.0f}, {2.9f, 6.8f, 3.6f}};
    env.obs[1] = {{2.2f, 7.8f, 0.0f}, {2.9f, 10.0f, 3.6f}};
    env.obs[2] = {{4.7f, 3.0f, 0.0f}, {5.4f, 10.0f, 3.4f}};
    env.obs[3] = {{4.7f, 0.0f, 0.0f}, {5.4f, 1.8f, 3.4f}};
    env.obs[4] = {{7.1f, 0.0f, 0.0f}, {7.8f, 5.8f, 3.8f}};
    env.obs[5] = {{7.1f, 7.0f, 0.0f}, {7.8f, 10.0f, 3.8f}};
    env.obs[6] = {{3.3f, 4.1f, 0.0f}, {4.2f, 5.2f, 2.3f}};
    env.obs[7] = {{5.9f, 5.4f, 1.8f}, {6.8f, 6.6f, 4.2f}};
}

bool is_state_free(const Env4D &env, const State4 &s, float *clearance_out) {
    for (int d = 0; d < DIM; d++) {
        if (s.q[d] < env.b_min[d] || s.q[d] > env.b_max[d]) return false;
    }
    float min_clr = 1e6f;
    for (int i = 0; i < env.n_obs; i++) {
        const BoxObs &b = env.obs[i];
        float dx = 0.0f, dy = 0.0f, dz = 0.0f;
        if (s.q[0] < b.lo[0]) dx = b.lo[0] - s.q[0]; else if (s.q[0] > b.hi[0]) dx = s.q[0] - b.hi[0];
        if (s.q[1] < b.lo[1]) dy = b.lo[1] - s.q[1]; else if (s.q[1] > b.hi[1]) dy = s.q[1] - b.hi[1];
        if (s.q[2] < b.lo[2]) dz = b.lo[2] - s.q[2]; else if (s.q[2] > b.hi[2]) dz = s.q[2] - b.hi[2];
        float d = sqrtf(dx * dx + dy * dy + dz * dz) - env.agent_rad;
        if (d <= 0.0f) return false;
        if (d < min_clr) min_clr = d;
    }
    if (clearance_out) *clearance_out = min_clr;
    return true;
}

bool is_edge_free(const Env4D &env, const State4 &a, const State4 &b, float res) {
    float d = state_dist(a, b);
    int steps = (int)(d / res) + 1;
    if (steps < 2) steps = 2;
    if (steps > 40) steps = 40;
    for (int k = 1; k < steps; k++) {
        float t = (float)k / (float)steps;
        State4 m;
        for (int i = 0; i < DIM; i++) m.q[i] = a.q[i] + t * (b.q[i] - a.q[i]);
        if (!is_state_free(env, m, nullptr)) return false;
    }
    return true;
}

float edge_cost(const Env4D &env, const State4 &a, const State4 &b) {
    float d = state_dist(a, b);
    State4 mid;
    for (int i = 0; i < DIM; i++) mid.q[i] = 0.5f * (a.q[i] + b.q[i]);
    float clr = 1.0f;
    is_state_free(env, mid, &clr);
    return d * (1.0f + 0.18f / (clr + 0.25f));
}

static void detach_child(RrtStarNode *nodes, int32_t node_id) {
    int32_t p = nodes[node_id].parent;
    if (p < 0) return;
    int32_t cur = nodes[p].first_child;
    int32_t prev = -1;
    while (cur >= 0) {
        if (cur == node_id) {
            if (prev < 0) nodes[p].first_child = nodes[cur].next_sibling;
            else nodes[prev].next_sibling = nodes[cur].next_sibling;
            nodes[cur].next_sibling = -1;
            return;
        }
        prev = cur;
        cur = nodes[cur].next_sibling;
    }
}

static void attach_child(RrtStarNode *nodes, int32_t parent_id, int32_t child_id) {
    nodes[child_id].parent = parent_id;
    nodes[child_id].next_sibling = nodes[parent_id].first_child;
    nodes[parent_id].first_child = child_id;
}

static void propagate_subtree_cost(RrtStarNode *nodes, int32_t root_id, float delta) {
    int32_t stack[256];
    int32_t sp = 0;
    for (int32_t c = nodes[root_id].first_child; c >= 0; c = nodes[c].next_sibling) {
        if (sp < 256) stack[sp++] = c;
    }
    while (sp > 0) {
        int32_t u = stack[--sp];
        nodes[u].cost += delta;
        for (int32_t c = nodes[u].first_child; c >= 0; c = nodes[c].next_sibling) {
            if (sp < 256) stack[sp++] = c;
        }
    }
}

static float u01(uint64_t *rng) {
    return (float)(glorp_splitmix64(rng) >> 40) * (1.0f / 16777216.0f);
}

RrtStarSummary run_rrt_star(const Env4D &env, const State4 &start, const State4 &goal,
                            int32_t max_iters, uint64_t seed)
{
    RrtStarSummary sum{false, 0, 0, 1e9f, 1e9f, 0};
    RrtStarNode *nodes = (RrtStarNode *)glorp_malloc((size_t)MAX_RRT_NODES * sizeof(RrtStarNode));
    KdTree kd;
    kd.init(MAX_RRT_NODES);

    nodes[0] = {start, -1, -1, -1, 0.0f};
    int32_t n_nodes = 1;
    kd.insert(0, start);
    gc_rrtstar_init_root(start.q[0], start.q[1], start.q[2], start.q[3]);

    uint64_t rng = seed;
    const float eta = 1.25f;
    const float gamma_rrt = 5.5f;
    const float goal_tol = 0.85f;
    int32_t near_buf[MAX_NEAR];

    int32_t best_goal_node = -1;
    float best_goal_cost = 1e30f;

    for (int32_t iter = 0; iter < max_iters && n_nodes < MAX_RRT_NODES; iter++) {
        State4 x_rand;
        if ((iter % 16) == 0) {
            x_rand = goal;
        } else {
            for (int d = 0; d < DIM; d++) {
                x_rand.q[d] = env.b_min[d] + u01(&rng) * (env.b_max[d] - env.b_min[d]);
            }
        }

        float d2_near = 0.0f;
        int32_t idx_near = kd.nearest(x_rand, &d2_near);
        if (idx_near < 0) continue;

        float d = sqrtf(d2_near);
        State4 x_new = x_rand;
        if (d > eta) {
            float alpha = eta / d;
            for (int i = 0; i < DIM; i++) {
                x_new.q[i] = nodes[idx_near].pos.q[i] + alpha * (x_rand.q[i] - nodes[idx_near].pos.q[i]);
            }
        }

        if (!is_state_free(env, x_new, nullptr)) continue;
        if (!is_edge_free(env, nodes[idx_near].pos, x_new, 0.16f)) continue;

        /* RRT* shrinking search radius r_n = min(eta * 1.45, gamma * (log(n+1)/(n+1))^(1/4)) */
        float n_f = (float)(n_nodes + 1);
        float rn = gamma_rrt * powf(logf(n_f) / n_f, 0.25f);
        if (rn > eta * 1.45f) rn = eta * 1.45f;
        if (rn < 0.75f) rn = 0.75f;

        int32_t n_near = kd.near_radius(x_new, rn, near_buf, MAX_NEAR);

        /* Choose optimal collision-free parent */
        int32_t best_parent = idx_near;
        float best_cost = nodes[idx_near].cost + edge_cost(env, nodes[idx_near].pos, x_new);

        for (int32_t k = 0; k < n_near; k++) {
            int32_t cand = near_buf[k];
            float c = nodes[cand].cost + edge_cost(env, nodes[cand].pos, x_new);
            if (c < best_cost && is_edge_free(env, nodes[cand].pos, x_new, 0.16f)) {
                best_cost = c;
                best_parent = cand;
            }
        }

        int32_t new_id = n_nodes++;
        nodes[new_id] = {x_new, -1, -1, -1, best_cost};
        attach_child(nodes, best_parent, new_id);
        kd.insert(new_id, x_new);
        gc_rrtstar_add_node(best_parent, x_new.q[0], x_new.q[1], x_new.q[2], x_new.q[3], best_cost);

        /* Rewire local neighborhood */
        for (int32_t k = 0; k < n_near; k++) {
            int32_t nb = near_buf[k];
            if (nb == best_parent || nb == 0) continue;
            float new_nb_cost = best_cost + edge_cost(env, x_new, nodes[nb].pos);
            if (new_nb_cost + 1e-5f < nodes[nb].cost && is_edge_free(env, x_new, nodes[nb].pos, 0.16f)) {
                float delta = new_nb_cost - nodes[nb].cost;
                detach_child(nodes, nb);
                attach_child(nodes, new_id, nb);
                nodes[nb].cost = new_nb_cost;
                propagate_subtree_cost(nodes, nb, delta);
                gc_rrtstar_rewire(nb, new_id, new_nb_cost);
                sum.rewire_count++;
            }
        }

        /* Update best goal connection */
        float dg = state_dist(x_new, goal);
        if (dg <= goal_tol && is_edge_free(env, x_new, goal, 0.16f)) {
            float total_c = nodes[new_id].cost + edge_cost(env, x_new, goal);
            if (total_c < best_goal_cost) {
                best_goal_cost = total_c;
                best_goal_node = new_id;
                sum.goal_reached = true;
            }
        }
        if (best_goal_node >= 0) {
            float cur_g = nodes[best_goal_node].cost + edge_cost(env, nodes[best_goal_node].pos, goal);
            if (cur_g < best_goal_cost) best_goal_cost = cur_g;
        }
        if (iter == max_iters / 2 && best_goal_node >= 0) {
            sum.cost_mid = best_goal_cost;
        }
    }

    sum.total_nodes = n_nodes;
    sum.cost_final = (best_goal_node >= 0) ? best_goal_cost : 9999.0f;
    if (sum.cost_mid > 1e8f) sum.cost_mid = sum.cost_final;

    gc_rrtstar_build_kd(kd.pool, kd.count);
    sum.gc_digest = gc_rrtstar_verify_tree(best_goal_node >= 0 ? best_goal_node : (n_nodes - 1));

    glorp_free(kd.pool);
    glorp_free(nodes);
    return sum;
}

} // namespace rrtstar
