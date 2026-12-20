#include "swe.h"

static uint64_t fnv_quant(uint64_t h, double v, double scale) {
    if (!isfinite(v)) return glorp_fnv1a64_u64(h, 0xBADBADBADBADULL);
    int64_t q = (int64_t)(v * scale + (v >= 0.0 ? 0.5 : -0.5));
    return glorp_fnv1a64_u64(h, (uint64_t)q);
}

static uint64_t hash_grid(uint64_t h, const SweGrid *g) {
    int n = g->nx * g->ny;
    for (int i = 0; i < n; i++) {
        h = fnv_quant(h, g->h[i], 1e5);
        h = fnv_quant(h, g->hu[i], 1e5);
        h = fnv_quant(h, g->hv[i], 1e5);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t checksum = glorp_fnv1a64_init();

    /* 1. Radial Gaussian droplet ripple: check volume conservation and radial symmetry */
    SweGrid *g1 = swe_create(40, 40, 1.0, 1.0, 0.005);
    scenario_radial_ripple(g1);
    double v0 = swe_total_volume(g1);
    double t1 = 0.0;
    for (int step = 0; step < 50; step++) {
        t1 += swe_step_lax_wendroff(g1, 0.42);
    }
    double v1 = swe_total_volume(g1);
    if (fabs(v1 - v0) > 1e-6 * v0) return 0xDEAD2001ULL;
    /* Check radial symmetry between (10,10) and (29,29) */
    double h_a = g1->h[10 * 40 + 10];
    double h_b = g1->h[29 * 40 + 29];
    if (fabs(h_a - h_b) > 1e-9) return 0xDEAD2002ULL;
    checksum = fnv_quant(checksum, t1, 1e5);
    checksum = hash_grid(checksum, g1);

    /* 2. Partial dam-break with wet/dry inundation over sloped floodplain + shoal */
    SweGrid *g2 = swe_create(44, 44, 1.0, 1.0, 0.022);
    scenario_partial_dam_break(g2);
    double dv0 = swe_total_volume(g2);
    double t2 = 0.0;
    for (int step = 0; step < 65; step++) {
        t2 += swe_step_lax_wendroff(g2, 0.25);
    }
    double dv1 = swe_total_volume(g2);
    if (fabs(dv1 - dv0) > 5e-3 * dv0) return 0xDEAD2003ULL;
    checksum = fnv_quant(checksum, t2, 1e5);
    checksum = hash_grid(checksum, g2);

    /* 3. Subcritical river channel flow over submerged bump */
    SweGrid *g3 = swe_create(48, 16, 1.0, 1.0, 0.018);
    scenario_river_over_bump(g3);
    double t3 = 0.0;
    for (int step = 0; step < 50; step++) {
        t3 += swe_step_lax_wendroff(g3, 0.40);
    }
    checksum = fnv_quant(checksum, t3, 1e5);
    checksum = hash_grid(checksum, g3);

    return checksum;
}
