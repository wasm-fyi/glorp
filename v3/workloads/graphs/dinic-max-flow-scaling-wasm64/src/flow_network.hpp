#ifndef FLOW_NETWORK_HPP
#define FLOW_NETWORK_HPP

#include <stdint.h>

struct ResidualEdge {
    int32_t to;
    int32_t next;
    uint64_t cap;
    uint64_t orig_cap;
};

struct FlowNetwork {
    int32_t n;
    int32_t m_pairs;
    int32_t edge_cap;
    int32_t *head;
    ResidualEdge *edges;
    uint64_t max_edge_cap;

    void init(int32_t num_vertices, int32_t max_directed_edges);
    void add_edge(int32_t u, int32_t v, uint64_t cap);
};

void build_layered_bottleneck_net(FlowNetwork &net, int32_t layers, int32_t width, uint64_t seed);
void build_grid_scaling_net(FlowNetwork &net, int32_t rows, int32_t cols, uint64_t seed);
void build_dense_circulation_net(FlowNetwork &net, int32_t n, int32_t edges_per_node, uint64_t seed);

#endif // FLOW_NETWORK_HPP
