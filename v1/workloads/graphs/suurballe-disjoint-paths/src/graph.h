#ifndef GRAPH_H
#define GRAPH_H

#include <stdint.h>
#include <stdbool.h>

#define INF_COST ((int64_t)0x3fffffffffffffffLL)

typedef struct {
    int32_t u;
    int32_t v;
    int32_t w;
} DirEdge;

typedef struct {
    int32_t n;
    int32_t m;
    int32_t cap_m;
    DirEdge *edges;
} Graph;

typedef struct {
    int32_t *edges1;
    int32_t len1;
    int32_t *edges2;
    int32_t len2;
    int64_t total_cost;
    int64_t p1_cost;
    int64_t greedy_two_cost;
    bool feasible;
    bool verified;
} DisjointPairResult;

Graph *graph_create(int32_t n, int32_t cap_m);
void graph_add_edge(Graph *g, int32_t u, int32_t v, int32_t w);
void graph_add_bidir(Graph *g, int32_t u, int32_t v, int32_t w);

DisjointPairResult suurballe_edge_disjoint(const Graph *g, int32_t s, int32_t t);
DisjointPairResult suurballe_vertex_disjoint(const Graph *g, int32_t s, int32_t t);
bool verify_disjoint_result(const Graph *g, int32_t s, int32_t t, const DisjointPairResult *res, bool check_vertex_disjoint);

Graph *build_trap_diamond(void);
Graph *build_layered_mesh(int32_t layers, int32_t width, uint64_t seed);
Graph *build_fattree_core(int32_t k_pods, uint64_t seed);
Graph *build_random_wan(int32_t n, int32_t m_bidir, uint64_t seed);

#endif
