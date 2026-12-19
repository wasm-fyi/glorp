#ifndef CAHN_HILLIARD_HPP
#define CAHN_HILLIARD_HPP

#include <stdint.h>
#include "kiss_fftnd.h"

namespace ch {

constexpr int GRID_N = 64;
constexpr int GRID_CELLS = GRID_N * GRID_N;

struct SimParams {
    float domain_len;
    float dt;
    float mobility;
    float kappa;
    float stab_s;
    float mean_phi;
    int steps;
    uint64_t seed;
};

struct SimMetrics {
    double initial_energy;
    double final_energy;
    double initial_mass;
    double final_mass;
    double mean_k_scale;
    uint64_t coarse_hash;
};

struct SimulationState {
    kiss_fftnd_cfg fft_fwd;
    kiss_fftnd_cfg fft_inv;

    alignas(16) float phi[GRID_CELLS];
    alignas(16) float fprime[GRID_CELLS];

    alignas(16) kiss_fft_cpx buf_in[GRID_CELLS];
    alignas(16) kiss_fft_cpx buf_phi_hat[GRID_CELLS];
    alignas(16) kiss_fft_cpx buf_fp_hat[GRID_CELLS];
    alignas(16) kiss_fft_cpx buf_out[GRID_CELLS];

    // Precomputed spectral multipliers (duplicated per re/im lane for SIMD128)
    alignas(16) float num_mul[GRID_CELLS * 2];
    alignas(16) float rhs_mul[GRID_CELLS * 2];
    alignas(16) float k2_grid[GRID_CELLS];

    SimParams params;
};

bool init_simulation(SimulationState &st, const SimParams &params);
void run_steps_tail(SimulationState &st, int steps_remaining);
SimMetrics measure_metrics(SimulationState &st);

} // namespace ch

#endif
