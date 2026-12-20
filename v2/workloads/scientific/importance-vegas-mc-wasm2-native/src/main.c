#include "vegas.h"

static uint64_t mix_double(uint64_t h, double x) {
    int64_t q = (int64_t)(x * 1e6 + (x >= 0.0 ? 0.5 : -0.5));
    h = glorp_fnv1a64_u64(h, (uint64_t)q);
    if (x == 0.0) return glorp_fnv1a64_u64(h, 0);
    union { double d; uint64_t u; } u;
    u.d = x;
    return glorp_fnv1a64_u64(h, u.u);
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    /* 1. 4D Bimodal Gaussian Peaks (4^4 = 256 strata, 8 samples/stratum = 2048 evals/stage) */
    VegasGrid *vg4 = vegas_create(4, VEGAS_NBINS, 4, 8, 1.5, 0x123456789ABCDEF0ULL);
    VegasResult res4;
    vegas_run(vg4, integrand_bimodal_gauss_4d, NULL, 5, 5, &res4);
    double exact4 = exact_bimodal_gauss_4d();
    if (fabs(res4.estimate - exact4) > 0.06) return 0xDEAD0001ULL;
    if (res4.final_stage_std_err >= res4.initial_std_err * 0.5) return 0xDEAD0002ULL;
    h = mix_double(h, res4.estimate);
    h = mix_double(h, res4.std_err);
    h = mix_double(h, res4.chi2_per_dof);

    /* 2. 5D Sharp Cauchy Peaks (exact integral == 1.0, 3^5 = 243 strata, 8 samples/stratum) */
    VegasGrid *vg5 = vegas_create(5, VEGAS_NBINS, 3, 8, 1.4, 0xCAFEBABE00001111ULL);
    VegasResult res5;
    vegas_run(vg5, integrand_cauchy_5d, NULL, 5, 5, &res5);
    if (fabs(res5.estimate - 1.0) > 0.05) return 0xDEAD0003ULL;
    if (res5.final_stage_std_err >= res5.initial_std_err * 0.4) return 0xDEAD0004ULL;
    h = mix_double(h, res5.estimate);
    h = mix_double(h, res5.std_err);
    h = mix_double(h, res5.chi2_per_dof);

    /* 3. 6D Coupled Ridge + Oscillatory Integrand (2^6 = 64 strata, 16 samples/stratum) */
    VegasGrid *vg6 = vegas_create(6, VEGAS_NBINS, 2, 16, 1.2, 0x9E3779B97F4A7C15ULL);
    VegasResult res6;
    vegas_run(vg6, integrand_coupled_ridge_6d, NULL, 5, 5, &res6);
    if (res6.estimate <= 0.01 || res6.std_err <= 0.0) return 0xDEAD0005ULL;
    if (res6.final_stage_std_err >= res6.initial_std_err * 0.6) return 0xDEAD0006ULL;
    h = mix_double(h, res6.estimate);
    h = mix_double(h, res6.std_err);
    h = mix_double(h, res6.chi2_per_dof);

    /* Mix refined grid quantile coordinates to verify grid adaptation */
    for (int d = 0; d < 4; d++) {
        h = mix_double(h, vg4->xi[d * (VEGAS_NBINS + 1) + VEGAS_NBINS / 2]);
    }
    for (int d = 0; d < 5; d++) {
        h = mix_double(h, vg5->xi[d * (VEGAS_NBINS + 1) + VEGAS_NBINS / 2]);
    }

    return h;
}
