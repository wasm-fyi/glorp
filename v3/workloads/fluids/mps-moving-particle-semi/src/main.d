module main;

import mps_types;
import mps_kernel;
import mps_poisson;

nothrow @nogc:

extern(C) ulong mps_hash_state(
    const float* px, const float* py, const float* vx, const float* vy,
    const float* press, uint count, float peak_p,
    uint cg_iters, uint collisions
);

private __gshared MpsState g_mps;

extern(C) ulong benchmark() {
    initSlammingDomain(&g_mps);

    for (uint step = 0; step < 26; step++) {
        buildSpatialHashAndNeighbors(&g_mps, false);
        explicitPredictorStep(&g_mps);
        buildSpatialHashAndNeighbors(&g_mps, true);
        solvePressurePoissonCG(&g_mps);
        pressureCorrectionStep(&g_mps);
    }

    return mps_hash_state(
        g_mps.px.ptr, g_mps.py.ptr, g_mps.vx.ptr, g_mps.vy.ptr,
        g_mps.press.ptr, g_mps.fluid_end, g_mps.peak_hull_p,
        g_mps.total_cg_iters, g_mps.total_collisions
    );
}
