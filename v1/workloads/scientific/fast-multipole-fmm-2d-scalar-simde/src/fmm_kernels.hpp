#pragma once

#include "quadtree.hpp"
#include "complex_simd.hpp"

namespace fmm {

struct FmmStats {
    int32_t num_particles;
    int32_t num_nodes;
    int32_t num_leaves;
    int32_t max_level;
    int32_t list1_pairs;
    int32_t list2_pairs;
    int32_t list3_pairs;
    int32_t list4_pairs;
    double max_rel_phi_err;
    double max_rel_force_err;
    double total_energy;
};

void fmm_solve(QuadTree &tree, const Particle *particles, int32_t n,
               const FmmTables &tables, PotentialField *out);

void fmm_direct_subset(const Particle *particles, int32_t n,
                       const int32_t *sample_indices, int32_t num_samples,
                       PotentialField *out_exact);

} // namespace fmm
