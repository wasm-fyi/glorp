#include "glorp_shim.h"
#include "harmonic.hpp"
#include "xxhash.h"
#include <stdint.h>

static inline int32_t quant_i32(float v, float scale) {
    float x = v * scale;
    if (x > 2147483520.0f) return INT32_MAX;
    if (x < -2147483648.0f) return INT32_MIN;
    return static_cast<int32_t>(x >= 0.0f ? x + 0.5f : x - 0.5f);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    auto *grid = static_cast<HarmonicGrid *>(glorp_malloc(sizeof(HarmonicGrid)));
    build_maze_world(*grid);

    float residual = 0.0f;
    int iters = solve_harmonic_sor(*grid, 360, 2e-5f, &residual);

    /* Six starting poses: inside U-trap #1, inside U-trap #2, corners, and behind baffles */
    const float starts[6][2] = {
        {22.0f, 25.0f},
        {24.0f, 58.0f},
        {8.0f, 8.0f},
        {8.0f, 70.0f},
        {52.0f, 12.0f},
        {52.0f, 70.0f},
    };

    int32_t qbuf[64];
    int qi = 0;
    qbuf[qi++] = iters;
    qbuf[qi++] = quant_i32(residual, 1000000.0f);

    /* Sample interior potential values across the grid */
    for (int y = 8; y < GRID_H; y += 16) {
        for (int x = 8; x < GRID_W; x += 16) {
            qbuf[qi++] = quant_i32(grid->phi[y * GRID_W + x], 100000.0f);
        }
    }

    for (int r = 0; r < 6; ++r) {
        NavResult nav = navigate_harmonic_path(*grid, starts[r][0], starts[r][1], 600);
        qbuf[qi++] = quant_i32(nav.final_x, 1000.0f);
        qbuf[qi++] = quant_i32(nav.final_y, 1000.0f);
        qbuf[qi++] = quant_i32(nav.path_len, 1000.0f);
        qbuf[qi++] = nav.reached_goal;
        qbuf[qi++] = nav.steps_taken;
    }

    uint64_t h1 = XXH64(grid->phi, sizeof(grid->phi), 0x9E3779B97F4A7C15ULL);
    return XXH64(qbuf, static_cast<size_t>(qi) * sizeof(int32_t), h1);
}
