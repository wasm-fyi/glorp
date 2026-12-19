#ifndef PRM_ROADMAP_HPP
#define PRM_ROADMAP_HPP

#include "cspace.hpp"

namespace prm {

static constexpr int32_t MAX_NODES = 320;
static constexpr int32_t MAX_K = 10;
static constexpr int32_t MAX_EDGES = 6400;

struct RoadmapEdge {
    int32_t to;
    float cost;
    int32_t next;
};

struct Roadmap {
    RobotCell cell;
    Config nodes[MAX_NODES];
    int32_t head[MAX_NODES];
    int32_t uf_parent[MAX_NODES];
    RoadmapEdge edges[MAX_EDGES];
    int32_t n_nodes;
    int32_t n_edges;
};

struct QueryResult {
    bool found;
    int32_t path_len;
    float raw_cost;
    float smooth_cost;
    int32_t expanded;
};

void build_prm_roadmap(Roadmap &rm, int32_t target_milestones);
QueryResult query_prm_astar(Roadmap &rm, const Config &start, const Config &goal);

} // namespace prm

extern "C" {
void gc_prm_reset(void);
void gc_prm_upload_nodes(const prm::Config *nodes, int32_t n_nodes);
void gc_prm_add_edge(int32_t u, int32_t v, float cost);
uint64_t gc_prm_validate_and_score(const float *joint_weights, int32_t n_queries, const int32_t *query_pairs);
}

#endif
