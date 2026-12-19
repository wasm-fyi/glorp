#include "ls_types.h"
#include "xxhash.h"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

static inline float min_f(float a, float b) { return a < b ? a : b; }

void ls_init_fields(LevelSetGrid *g) {
    g->phi = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->phi0 = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->phi1 = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->phi2 = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->rhs = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->vx = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->vy = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->vz = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->fmm_dist = (float *)glorp_malloc((size_t)LS_TOTAL * sizeof(float));
    g->heap = (FmmHeapItem *)glorp_malloc((size_t)LS_TOTAL * sizeof(FmmHeapItem));
    g->heap_size = 0;
    g->pinch_events = 0;
    g->fmm_updates = 0;

    /* Two approaching liquid droplets + stb_perlin capillary ripple perturbation */
    for (int32_t z = 0; z < LS_NZ; z++) {
        float fz = (z + 0.5f) * LS_DX;
        for (int32_t y = 0; y < LS_NY; y++) {
            float fy = (y + 0.5f) * LS_DX;
            for (int32_t x = 0; x < LS_NX; x++) {
                float fx = (x + 0.5f) * LS_DX;
                int32_t idx = ls_idx(x, y, z);

                float dx1 = fx - 0.34f, dy1 = fy - 0.50f, dz1 = fz - 0.50f;
                float dx2 = fx - 0.66f, dy2 = fy - 0.50f, dz2 = fz - 0.52f;
                float d1 = sqrtf(dx1 * dx1 + dy1 * dy1 + dz1 * dz1) - 0.17f;
                float d2 = sqrtf(dx2 * dx2 + dy2 * dy2 + dz2 * dz2) - 0.15f;
                float ripple = 0.014f * stb_perlin_noise3(fx * 6.0f, fy * 6.0f, fz * 6.0f, 0, 0, 0);

                g->phi[idx] = min_f(d1, d2) + ripple;
            }
        }
    }
    g->initial_vol = ls_compute_volume(g);
}

static inline int32_t q_i32(float v) {
    if (v > 2e9f) return 2000000000;
    if (v < -2e9f) return -2000000000;
    return (int32_t)(v >= 0.0f ? (v + 0.5f) : (v - 0.5f));
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    LevelSetGrid grid;
    ls_init_fields(&grid);

    /* Initial FMM reinitialization to establish exact signed distance from perturbed droplets */
    ls_fmm_reinit(&grid);

    float t = 0.0f;
    float vol_trace = 0.0f;
    for (int32_t step = 0; step < 8; step++) {
        ls_update_velocity(&grid, t);
        float max_v = 0.0f;
        for (int32_t i = 0; i < LS_TOTAL; i++) {
            float vm = fabsf(grid.vx[i]) + fabsf(grid.vy[i]) + fabsf(grid.vz[i]);
            if (vm > max_v) max_v = vm;
        }
        float dt = ls_guard_cfl_dt(max_v, LS_DX, 0.45f);
        vol_trace = ls_advect_rk3(&grid, dt);
        t += dt;

        /* Alternate Sussman subcell PDE reinit and 3D Fast Marching reinit */
        if ((step & 1) == 0) {
            ls_sussman_reinit(&grid, 4, 0.35f * LS_DX);
        } else {
            ls_fmm_reinit(&grid);
        }
    }

    float eik_err = ls_eikonal_residual(&grid);

    XXH64_state_t *st = XXH64_createState();
    XXH64_reset(st, 0x4C53464D4DULL);

    /* Quantize phi deterministically for cross-engine bit-exactness */
    int32_t *qphi = (int32_t *)glorp_malloc((size_t)LS_TOTAL * sizeof(int32_t));
    for (int32_t i = 0; i < LS_TOTAL; i++) {
        qphi[i] = q_i32(grid.phi[i] * 8192.0f);
    }
    XXH64_update(st, qphi, (size_t)LS_TOTAL * sizeof(int32_t));

    uint32_t stats[4];
    stats[0] = (uint32_t)q_i32(vol_trace * 100000.0f);
    stats[1] = (uint32_t)q_i32(eik_err * 10000.0f);
    stats[2] = grid.pinch_events;
    stats[3] = grid.fmm_updates;
    XXH64_update(st, stats, sizeof(stats));

    uint64_t digest = XXH64_digest(st);
    digest ^= mm_fmm_digest(LS_TOTAL);
    return digest;
}
