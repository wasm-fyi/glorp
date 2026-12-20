#ifndef LK_SOLVER_HPP
#define LK_SOLVER_HPP

#include "candidate_graph.hpp"
#include "two_level_tree.hpp"
#include <stdint.h>

namespace tsp {

struct LKSolveStats {
    int64_t init_cost;
    int64_t best_cost;
    int64_t hk_lower_bound;
    int32_t kicks_performed;
    int32_t improving_moves;
    int32_t best_tour[MAX_CITIES];
};

/// Computes exact tour cost over `tour[0..n-1]`.
int64_t evaluate_tour_cost(const TSPInstance &inst, const int32_t *tour);

/// Runs Iterated Lin-Kernighan (Greedy NN init + 2-opt/3-opt + variable-depth LK + double-bridge kicks).
LKSolveStats solve_lin_kernighan(const TSPInstance &inst, int32_t num_kicks, uint64_t seed);

} // namespace tsp

#endif
