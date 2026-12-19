#include "blasius.hpp"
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

    const uint32_t steps = 1000;
    const double eta_max = 10.0;

    double *prof_f = (double *)glorp_malloc((steps + 1) * sizeof(double));
    double *prof_fp = (double *)glorp_malloc((steps + 1) * sizeof(double));
    double *prof_fpp = (double *)glorp_malloc((steps + 1) * sizeof(double));
    if (!prof_f || !prof_fp || !prof_fpp) return 0xDEAD0001ULL;

    BoundaryLayerResult bl = solve_blasius_rk4(eta_max, steps, prof_f, prof_fp, prof_fpp);

    // Physical invariants:
    //   f''(0) = 0.332057336215...
    //   theta  = 2 * f''(0) = 0.66411467...
    //   H      = delta* / theta = 2.591...
    if (fabs(bl.residual) > 1e-10) return 0xDEAD0002ULL;
    if (fabs(bl.wall_shear_fpp0 - 0.332057336) > 1e-6) return 0xDEAD0003ULL;
    if (fabs(bl.momentum_thick - 2.0 * bl.wall_shear_fpp0) > 1e-4) return 0xDEAD0004ULL;
    if (fabs(bl.shape_factor - 2.591) > 0.01) return 0xDEAD0005ULL;

    uint64_t checksum = glorp_fnv1a64_init();
    checksum = glorp_fnv1a64_u64(checksum, f64_bits(bl.wall_shear_fpp0));
    checksum = glorp_fnv1a64_u64(checksum, f64_bits(bl.displacement_thick));
    checksum = glorp_fnv1a64_u64(checksum, f64_bits(bl.momentum_thick));
    checksum = glorp_fnv1a64_u64(checksum, f64_bits(bl.shape_factor));

    for (uint32_t i = 0; i <= steps; i++) {
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(prof_f[i]));
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(prof_fp[i]));
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(prof_fpp[i]));
    }

    // Local wall skin-friction coefficient C_f(x) = 2*f''(0)/sqrt(Re_x)
    const double re_list[] = {
        1.0e4, 2.5e4, 5.0e4, 1.0e5, 2.0e5, 3.5e5, 5.0e5, 8.0e5, 1.0e6
    };
    for (size_t i = 0; i < sizeof(re_list) / sizeof(re_list[0]); i++) {
        double cf = (2.0 * bl.wall_shear_fpp0) / sqrt(re_list[i]);
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(cf));
    }

    // Falkner-Skan wedge-flow family across adverse and favorable pressure gradients
    const double betas[] = {-0.16, -0.10, 0.0, 0.25, 0.5, 1.0, 1.5};
    double prev_shear = -1.0;
    for (size_t i = 0; i < sizeof(betas) / sizeof(betas[0]); i++) {
        BoundaryLayerResult fs = solve_falkner_skan_rk4(betas[i], 8.0, 600);
        if (fabs(fs.residual) > 1e-9 || fs.wall_shear_fpp0 <= prev_shear) {
            return 0xDEAD0010ULL + i;
        }
        prev_shear = fs.wall_shear_fpp0;
        checksum = glorp_fnv1a64_u64(checksum, f64_bits(fs.wall_shear_fpp0));
    }

    return checksum;
}
