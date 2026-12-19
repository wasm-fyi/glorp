#include "ocean.hpp"
#include "glorp_shim.h"
#include <math.h>

static OceanSpectrum g_spec;
static OceanFrame g_frame;

static inline int64_t round_q(float x, float scale) {
    float v = x * scale;
    if (v > 1e8f) v = 1e8f;
    if (v < -1e8f) v = -1e8f;
    return (int64_t)(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    OceanParams params = {
        /* patch_size */ 200.0f,
        /* wind_speed */ 24.0f,
        /* wind_dir_x */ 0.8f,
        /* wind_dir_z */ 0.6f,
        /* phillips_a */ 0.00045f,
        /* damping_l  */ 0.12f,
        /* choppiness */ -1.15f,
        /* gravity    */ 9.81f
    };

    ocean_init_spectrum(&g_spec, params, 0x54455353454E444FULL);

    static const float times[4] = { 0.25f, 1.75f, 4.50f, 9.00f };
    uint64_t h = glorp_fnv1a64_init();

    for (int f = 0; f < 4; f++) {
        ocean_evaluate_frame(&g_spec, params, times[f], &g_frame);

        /* Parseval identity check: spatial mean |h|^2 == sum |h_tilde|^2 */
        if (g_frame.spec_energy <= 1e-6f || g_frame.spatial_energy <= 1e-6f) {
            return 0xDEAD0010ULL;
        }
        float ratio = g_frame.spatial_energy / g_frame.spec_energy;
        if (ratio < 0.98f || ratio > 1.02f) {
            return 0xDEAD0011ULL;
        }

        h = glorp_fnv1a64_u64(h, (uint64_t)g_frame.foam_count);
        h = glorp_fnv1a64_u64(h, (uint64_t)round_q(g_frame.max_crest, 10000.0f));
        h = glorp_fnv1a64_u64(h, (uint64_t)round_q(g_frame.spatial_energy, 10000.0f));

        for (int i = 0; i < OCEAN_CELLS; i += 8) {
            h = glorp_fnv1a64_u64(h, (uint64_t)round_q(g_frame.height[i], 10000.0f));
            h = glorp_fnv1a64_u64(h, (uint64_t)round_q(g_frame.disp_x[i], 10000.0f));
            h = glorp_fnv1a64_u64(h, (uint64_t)round_q(g_frame.disp_z[i], 10000.0f));
            h = glorp_fnv1a64_u64(h, (uint64_t)round_q(g_frame.norm_x[i], 10000.0f));
            h = glorp_fnv1a64_u64(h, (uint64_t)round_q(g_frame.norm_y[i], 10000.0f));
            h = glorp_fnv1a64_u64(h, (uint64_t)round_q(g_frame.jacobian[i], 10000.0f));
        }
    }

    return h;
}
