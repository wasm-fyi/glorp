#ifndef MCMF_H
#define MCMF_H

#include <stdint.h>

typedef struct {
    uint32_t from;
    uint32_t to;
    int32_t cap;
    int32_t flow;
    int32_t cost;
    uint32_t next;
} ResidualEdge;

typedef struct {
    uint32_t n;
    uint32_t edge_cnt;
    uint32_t edge_cap;
    uint32_t *head;
    ResidualEdge *edges;
} FlowNet;

typedef struct {
    int64_t total_flow;
    int64_t total_cost;
    uint32_t augment_steps;
    uint32_t saturated_edges;
    uint64_t digest;
} McmfReport;

FlowNet net_create(uint32_t n, uint32_t max_directed_edges);
void net_add_edge(FlowNet *net, uint32_t u, uint32_t v, int32_t cap, int32_t cost);
McmfReport solve_mcmf_ssp(FlowNet *net, uint32_t source, uint32_t sink, int64_t max_demand);

#endif
