#include "cahn_hilliard.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>

static ch::SimulationState g_state;

static inline uint64_t quant_i64(double x, double scale) {
    double v = x * scale;
    int64_t q = static_cast<int64_t>(v >= 0.0 ? v + 0.5 : v - 0.5);
    return static_cast<uint64_t>(q);
}

static uint64_t run_quench_case(const ch::SimParams &params, uint64_t h) {
    if (!ch::init_simulation(g_state, params)) {
        return 0xDEAD0001ULL;
    }
    const ch::SimMetrics m0 = ch::measure_metrics(g_state);
    ch::run_steps_tail(g_state, params.steps);
    const ch::SimMetrics m1 = ch::measure_metrics(g_state);

    // Physical invariant checks:
    // 1. Mass conservation across spectral semi-implicit stepping
    if (fabs(m1.final_mass - m0.initial_mass) > 0.1) {
        return 0xDEAD0002ULL;
    }
    // 2. Lyapunov free energy dissipation during spinodal decomposition
    if (m1.final_energy >= m0.initial_energy) {
        return 0xDEAD0003ULL;
    }

    h = glorp_fnv1a64_u64(h, quant_i64(m0.initial_mass, 1000.0));
    h = glorp_fnv1a64_u64(h, quant_i64(m1.final_mass, 1000.0));
    h = glorp_fnv1a64_u64(h, quant_i64(m0.initial_energy, 100.0));
    h = glorp_fnv1a64_u64(h, quant_i64(m1.final_energy, 100.0));
    h = glorp_fnv1a64_u64(h, quant_i64(m1.mean_k_scale, 1000.0));
    h = glorp_fnv1a64_u64(h, m1.coarse_hash);
    return h;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    // Case 1: 50/50 critical quench -> bicontinuous spinodal labyrinth
    const ch::SimParams p1{
        .domain_len = 64.0f,
        .dt         = 0.08f,
        .mobility   = 1.0f,
        .kappa      = 1.2f,
        .stab_s     = 2.0f,
        .mean_phi   = 0.0f,
        .steps      = 45,
        .seed       = 0xA110E5050ULL,
    };
    h = run_quench_case(p1, h);
    if ((h >> 32) == 0 && (h == 0xDEAD0001ULL || h == 0xDEAD0002ULL || h == 0xDEAD0003ULL)) {
        return h;
    }

    // Case 2: 35/65 off-critical quench -> droplet nucleation & Ostwald coarsening
    const ch::SimParams p2{
        .domain_len = 64.0f,
        .dt         = 0.08f,
        .mobility   = 1.0f,
        .kappa      = 1.0f,
        .stab_s     = 2.0f,
        .mean_phi   = -0.32f,
        .steps      = 45,
        .seed       = 0xB220F3565ULL,
    };
    h = run_quench_case(p2, h);

    return h;
}
