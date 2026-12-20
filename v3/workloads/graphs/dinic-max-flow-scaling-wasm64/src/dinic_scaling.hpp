#ifndef DINIC_SCALING_HPP
#define DINIC_SCALING_HPP

#include "flow_network.hpp"
#include <stdint.h>

struct DinicResult {
    uint64_t max_flow;
    uint64_t min_cut_cap;
    int32_t scale_phases;
    int32_t bfs_runs;
    int32_t cut_edges;
    uint8_t valid;
    uint64_t flow_digest;
};

DinicResult run_dinic_capacity_scaling(FlowNetwork &net, int32_t source, int32_t sink);

#endif // DINIC_SCALING_HPP
