#include "poisson.h"
#include "glorp_shim.h"

static void alloc_planar(PlanarImage *img) {
    for (int c = 0; c < 3; ++c) {
        img->ch[c] = (float *)glorp_malloc(sizeof(float) * N_PIX);
    }
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    PoissonWorkspace ws;
    alloc_planar(&ws.target);
    alloc_planar(&ws.source);
    alloc_planar(&ws.rhs);
    alloc_planar(&ws.solution);
    ws.mask = (uint8_t *)glorp_malloc(N_PIX);
    ws.res_fine = (float *)glorp_malloc(sizeof(float) * N_PIX);
    ws.rhs_coarse = (float *)glorp_malloc(sizeof(float) * COARSE_PIX);
    ws.sol_coarse = (float *)glorp_malloc(sizeof(float) * COARSE_PIX);
    ws.mask_coarse = (uint8_t *)glorp_malloc(COARSE_PIX);
    ws.out_rgba8 = (uint8_t *)glorp_malloc(N_PIX * 4u);

    uint64_t h = glorp_fnv1a64_init();
    const float omegas[3] = { 1.86f, 1.84f, 1.86f };

    for (uint32_t scene_id = 0; scene_id < 3; ++scene_id) {
        CloneMode mode = CLONE_NORMAL;
        synthesize_clone_scene(scene_id, &ws, &mode);
        build_guidance_divergence(&ws, mode);

        SolveStats stats = {0};
        solve_poisson_multigrid_sor(&ws, omegas[scene_id], &stats);

        /* Solver must substantially reduce L2 Poisson residual */
        if (stats.mask_pixels == 0 || stats.final_residual >= stats.initial_residual * 0.01) {
            return 0xDEAD0001ULL + scene_id;
        }

        quantize_planar_to_rgba8(&ws.solution, ws.out_rgba8);

        h = glorp_fnv1a64_u64(h, (uint64_t)stats.mask_pixels);
        h = glorp_fnv1a64_u64(h, stats.seam_energy_q16);
        h = glorp_fnv1a64_u64(h, (uint64_t)(stats.final_residual * 1048576.0));
        h = glorp_fnv1a64_bytes(h, ws.out_rgba8, N_PIX * 4u);
    }

    return h;
}
