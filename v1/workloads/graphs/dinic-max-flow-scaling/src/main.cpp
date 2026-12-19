#include "dinic_scaling.hpp"
#include "flow_network.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t acc = 14695981039346656037ULL;

    for (int inst = 0; inst < 8; ++inst) {
        glorp_heap_reset();
        FlowNetwork net{};
        uint64_t seed = 0x55aa12349876fedcULL ^ (static_cast<uint64_t>(inst) * 0x9e3779b97f4a7c15ULL);

        if (inst < 3) {
            build_layered_bottleneck_net(net, 10 + inst * 4, 24 + inst * 8, seed);
        } else if (inst < 6) {
            int32_t dim = 16 + (inst - 3) * 6;
            build_grid_scaling_net(net, dim, dim, seed);
        } else {
            build_dense_circulation_net(net, 256 + (inst - 6) * 128, 12, seed);
        }

        DinicResult r = run_dinic_capacity_scaling(net, 0, net.n - 1);
        uint64_t rec[6] = {
            r.max_flow,
            r.min_cut_cap,
            static_cast<uint64_t>(r.scale_phases),
            static_cast<uint64_t>(r.bfs_runs),
            (static_cast<uint64_t>(r.cut_edges) << 8) | static_cast<uint64_t>(r.valid),
            r.flow_digest
        };
        acc = XXH64(rec, sizeof(rec), acc);
    }

    return acc;
}
