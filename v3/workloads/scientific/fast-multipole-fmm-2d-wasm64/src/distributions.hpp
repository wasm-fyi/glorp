#pragma once

#include "quadtree.hpp"

namespace fmm {

enum class DistributionKind : int32_t {
    ClusteredGalaxies = 0, // Non-uniform multi-cluster Gaussian plasma (deep adaptive tree)
    VortexRingDipole  = 1, // Concentric rings + harmonic perturbations
    PinchedPlasmaGrid = 2  // Perturbed lattice with localized high-density pinch
};

void generate_distribution(Particle *particles, int32_t n, DistributionKind kind, uint64_t seed);

} // namespace fmm
