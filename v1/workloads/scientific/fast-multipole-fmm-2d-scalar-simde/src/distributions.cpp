#include "distributions.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace fmm {

static inline double rand_unit(uint64_t *rng) {
    return static_cast<double>(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
}

static inline double rand_normal(uint64_t *rng) {
    // Box-Muller transform
    double u1 = rand_unit(rng);
    if (u1 < 1e-12) u1 = 1e-12;
    double u2 = rand_unit(rng);
    return sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI * u2);
}

void generate_distribution(Particle *particles, int32_t n, DistributionKind kind, uint64_t seed) {
    uint64_t rng = seed;
    double q_total = 0.0;

    if (kind == DistributionKind::ClusteredGalaxies) {
        static constexpr double cx[6] = {-0.72, 0.68, -0.15, 0.42, -0.62, 0.12};
        static constexpr double cy[6] = {-0.58, 0.61,  0.74, -0.52, 0.25, -0.08};
        static constexpr double rad[6] = {0.06, 0.045, 0.09, 0.035, 0.11, 0.16};

        for (int32_t i = 0; i < n; ++i) {
            int cluster = i % 6;
            double x = cx[cluster] + rad[cluster] * rand_normal(&rng);
            double y = cy[cluster] + rad[cluster] * rand_normal(&rng);
            // Keep inside [-1.5, 1.5]^2 with smooth clamping
            if (x < -1.45) x = -1.45 + 0.02 * rand_unit(&rng);
            if (x >  1.45) x =  1.45 - 0.02 * rand_unit(&rng);
            if (y < -1.45) y = -1.45 + 0.02 * rand_unit(&rng);
            if (y >  1.45) y =  1.45 - 0.02 * rand_unit(&rng);
            double q = ((i & 1) ? 1.0 : -1.0) * (0.4 + 0.8 * rand_unit(&rng));
            particles[i] = {x, y, q, static_cast<uint32_t>(i), 0ULL};
            q_total += q;
        }
    } else if (kind == DistributionKind::VortexRingDipole) {
        for (int32_t i = 0; i < n; ++i) {
            int ring = i % 3;
            double base_r = (ring == 0) ? 0.32 : ((ring == 1) ? 0.78 : 1.18);
            double theta = (2.0 * M_PI * static_cast<double>(i)) / static_cast<double>(n)
                         + 0.015 * rand_normal(&rng);
            double r = base_r + 0.035 * sin(5.0 * theta) + 0.012 * rand_normal(&rng);
            double x = r * cos(theta) + (ring == 0 ? 0.22 : -0.05);
            double y = r * sin(theta) + (ring == 2 ? 0.10 : -0.08);
            double q = sin(3.0 * theta + static_cast<double>(ring)) * (0.7 + 0.4 * rand_unit(&rng));
            particles[i] = {x, y, q, static_cast<uint32_t>(i), 0ULL};
            q_total += q;
        }
    } else {
        // PinchedPlasmaGrid: 75% perturbed grid + 25% dense core pinch
        int32_t grid_n = (n * 3) / 4;
        int32_t side = static_cast<int32_t>(sqrt(static_cast<double>(grid_n))) + 1;
        for (int32_t i = 0; i < grid_n; ++i) {
            int32_t gx = i % side;
            int32_t gy = i / side;
            double x = -1.2 + 2.4 * (static_cast<double>(gx) + 0.5) / static_cast<double>(side)
                     + 0.018 * (rand_unit(&rng) - 0.5);
            double y = -1.2 + 2.4 * (static_cast<double>(gy) + 0.5) / static_cast<double>(side)
                     + 0.018 * (rand_unit(&rng) - 0.5);
            double q = ((gx + gy) & 1 ? 0.65 : -0.65) + 0.25 * (rand_unit(&rng) - 0.5);
            particles[i] = {x, y, q, static_cast<uint32_t>(i), 0ULL};
            q_total += q;
        }
        for (int32_t i = grid_n; i < n; ++i) {
            double x = 0.31 + 0.025 * rand_normal(&rng);
            double y = -0.27 + 0.025 * rand_normal(&rng);
            double q = ((i & 1) ? 1.2 : -1.15) * (0.5 + 0.5 * rand_unit(&rng));
            particles[i] = {x, y, q, static_cast<uint32_t>(i), 0ULL};
            q_total += q;
        }
    }

    // Enforce global charge neutrality (sum q_i = 0) for physical electrostatic stability
    double q_shift = q_total / static_cast<double>(n);
    for (int32_t i = 0; i < n; ++i) {
        particles[i].q -= q_shift;
    }
}

} // namespace fmm
