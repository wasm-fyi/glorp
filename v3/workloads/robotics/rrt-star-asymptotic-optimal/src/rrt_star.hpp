#ifndef RRT_STAR_HPP
#define RRT_STAR_HPP

#include "kdtree.hpp"

namespace rrtstar {

struct BoxObs {
    float lo[3];
    float hi[3];
};

struct RrtStarNode {
    State4 pos;
    int32_t parent;
    int32_t first_child;
    int32_t next_sibling;
    float cost;
};

struct RrtStarSummary {
    bool goal_reached;
    int32_t total_nodes;
    int32_t rewire_count;
    float cost_mid;
    float cost_final;
    uint64_t gc_digest;
};

struct Env4D {
    float b_min[DIM];
    float b_max[DIM];
    float agent_rad;
    BoxObs obs[10];
    int32_t n_obs;
};

void init_warehouse_env(Env4D &env);
bool is_state_free(const Env4D &env, const State4 &s, float *clearance_out);
bool is_edge_free(const Env4D &env, const State4 &a, const State4 &b, float res);
float edge_cost(const Env4D &env, const State4 &a, const State4 &b);
RrtStarSummary run_rrt_star(const Env4D &env, const State4 &start, const State4 &goal,
                            int32_t max_iters, uint64_t seed);

} // namespace rrtstar

extern "C" {
void gc_rrtstar_reset(void);
void gc_rrtstar_init_root(float q0, float q1, float q2, float q3);
int32_t gc_rrtstar_add_node(int32_t parent_id, float q0, float q1, float q2, float q3, float cost);
void gc_rrtstar_rewire(int32_t node_id, int32_t new_parent_id, float new_cost);
void gc_rrtstar_build_kd(const rrtstar::KdNode *nodes, int32_t count);
uint64_t gc_rrtstar_verify_tree(int32_t goal_id);
}

#endif
