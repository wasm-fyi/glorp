#ifndef LK_INSTANCES_HPP
#define LK_INSTANCES_HPP

#include "candidate_graph.hpp"
#include <stdint.h>

namespace tsp {

/// 8x8 regular grid (64 cities, spacing 100 -> exact optimal tour length == 6400).
void build_grid_8x8(TSPInstance &inst);

/// Clustered multi-depot TSPLIB-style Euclidean instance.
void build_clustered_instance(TSPInstance &inst, int32_t n, int32_t clusters, uint64_t seed);

/// Uniform random Euclidean instance in [0, 10000]^2.
void build_uniform_instance(TSPInstance &inst, int32_t n, uint64_t seed);

/// Dual concentric ring + radial spokes instance.
void build_ring_hubs_instance(TSPInstance &inst, int32_t n, uint64_t seed);

} // namespace tsp

#endif
