#ifndef SA_SOLVER_H
#define SA_SOLVER_H

#include <stdint.h>

typedef enum {
    COOLING_LAM = 0,
    COOLING_GEOMETRIC = 1
} CoolingMode;

typedef struct {
    int32_t n;
    int64_t init_cost;
    int64_t best_cost;
    int32_t accepted_moves;
    int32_t total_steps;
    int32_t *best_perm;
} SAResult;

/// Solves a Euclidean TSP instance of `n` cities using Simulated Annealing
/// with O(1) 2-opt and relocation delta evaluation and Lam/geometric cooling.
SAResult solve_tsp_sa(int32_t n, const float *x, const float *y,
                      int32_t steps, CoolingMode mode, uint64_t seed);

/// Solves a Quadratic Assignment Problem (QAP) of size `n` (flow matrix F, distance matrix D)
/// using O(n) incremental swap delta evaluation and Lam adaptive cooling.
SAResult solve_qap_sa(int32_t n, const int32_t *flow, const int32_t *dist,
                      int32_t steps, CoolingMode mode, uint64_t seed);

#endif
