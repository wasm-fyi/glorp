#include "tunnel.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    TunnelGrid *grid = (TunnelGrid *)glorp_malloc(sizeof(TunnelGrid));
    AeroResult res_low_drag, res_high_drag;

    uint64_t h = 0xcbf29ce484222325ULL;

    // Configuration 1: Low-drag 22-degree fastback vehicle with subtle lip spoiler
    build_vehicle_sdf(grid, 22.0f, 0.03f);
    run_wind_tunnel(grid, 10, &res_low_drag);
    h = XXH64(grid->p, sizeof(grid->p), h);
    h = XXH64(grid->u, sizeof(grid->u), h);
    h = XXH64(&res_low_drag, sizeof(res_low_drag), h);

    // Configuration 2: High-drag 36-degree slant + tall rear wing
    build_vehicle_sdf(grid, 36.0f, 0.10f);
    run_wind_tunnel(grid, 10, &res_high_drag);
    h = XXH64(grid->p, sizeof(grid->p), h);
    h = XXH64(grid->v, sizeof(grid->v), h);
    h = XXH64(&res_high_drag, sizeof(res_high_drag), h);

    glorp_free(grid);
    return h;
}
