#include "cahn_hilliard.hpp"
#include "diagnostics.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <stdint.h>
#include <string.h>

static inline uint64_t f64_bits(double v) {
    uint64_t b = 0;
    memcpy(&b, &v, sizeof(b));
    return b;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    CahnHilliardSolver solver;
    uint64_t checksum = glorp_fnv1a64_init();

    // Regime 1: Critical 50/50 binary alloy spinodal decomposition (mean_phi = 0.0)
    if (!solver.init(0.0, 0.08, 0x4341484E32303236ULL, 1.15, 1.0, 0.025)) {
        return 0xDEAD0001ULL;
    }
    const CahnHilliardMetrics m1_0 = solver.compute_metrics();
    solver.step(40);
    const SpectralStats s1_early = analyze_structure_factor(solver.phi(), CahnHilliardSolver::N);
    solver.step(140);
    const CahnHilliardMetrics m1_1 = solver.compute_metrics();
    const SpectralStats s1_late = analyze_structure_factor(solver.phi(), CahnHilliardSolver::N);

    // Verify discrete mass conservation, free-energy dissipation, and domain coarsening
    if (fabs(m1_1.total_mass - m1_0.total_mass) > 1e-6) return 0xDEAD0002ULL;
    if (!(m1_1.free_energy < m1_0.free_energy)) return 0xDEAD0003ULL;
    if (!(s1_late.domain_length > s1_early.domain_length)) return 0xDEAD0004ULL;

    checksum = glorp_fnv1a64_u64(checksum, f64_bits(m1_1.free_energy));
    checksum = glorp_fnv1a64_u64(checksum, f64_bits(s1_late.domain_length));
    checksum = glorp_fnv1a64_u64(checksum, s1_late.spectrum_hash);
    for (uint32_t i = 0; i < CahnHilliardSolver::GRID_LEN; i++) {
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(solver.phi()[i]));
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(solver.mu()[i]));
    }

    // Regime 2: Off-critical oil-water droplet nucleation & Ostwald ripening (mean_phi = -0.32)
    if (!solver.init(-0.32, 0.10, 0x48494C4C49415244ULL, 1.15, 1.0, 0.025)) {
        return 0xDEAD0005ULL;
    }
    const CahnHilliardMetrics m2_0 = solver.compute_metrics();
    solver.step(40);
    const SpectralStats s2_early = analyze_structure_factor(solver.phi(), CahnHilliardSolver::N);
    solver.step(140);
    const CahnHilliardMetrics m2_1 = solver.compute_metrics();
    const SpectralStats s2_late = analyze_structure_factor(solver.phi(), CahnHilliardSolver::N);

    if (fabs(m2_1.total_mass - m2_0.total_mass) > 1e-6) return 0xDEAD0006ULL;
    if (!(m2_1.free_energy < m2_0.free_energy)) return 0xDEAD0007ULL;
    if (!(s2_late.domain_length > s2_early.domain_length)) return 0xDEAD0008ULL;

    checksum = glorp_fnv1a64_u64(checksum, f64_bits(m2_1.free_energy));
    checksum = glorp_fnv1a64_u64(checksum, f64_bits(s2_late.domain_length));
    checksum = glorp_fnv1a64_u64(checksum, s2_late.spectrum_hash);
    for (uint32_t i = 0; i < CahnHilliardSolver::GRID_LEN; i++) {
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(solver.phi()[i]));
    }

    return checksum;
}
