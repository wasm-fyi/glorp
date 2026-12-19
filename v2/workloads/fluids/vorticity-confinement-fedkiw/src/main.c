#include "fluid3d.h"
#include "glorp_shim.h"
#include <string.h>

static inline uint64_t f64_bits(double v) {
    uint64_t u;
    memcpy(&u, &v, sizeof(u));
    return u;
}

static inline uint32_t f32_bits(float v) {
    uint32_t u;
    memcpy(&u, &v, sizeof(u));
    return u;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    SmokeGrid3D *g = smoke_grid_create();
    uint64_t h = glorp_fnv1a64_init();

    const float dt = 0.035f;
    const float eps_vorticity = 2.6f;

    for (int step = 0; step < 16; step++) {
        double enstrophy = 0.0;
        double kinetic = 0.0;
        smoke_step(g, dt, eps_vorticity, step, &enstrophy, &kinetic);
        h = glorp_fnv1a64_u64(h, f64_bits(enstrophy));
        h = glorp_fnv1a64_u64(h, f64_bits(kinetic));
    }

    for (int i = 0; i < GRID_CELLS; i += 7) {
        h = glorp_fnv1a64_u64(h, (uint64_t)f32_bits(g->dens[i]));
        h = glorp_fnv1a64_u64(h, (uint64_t)f32_bits(g->wmag[i]));
        h = glorp_fnv1a64_u64(h, (uint64_t)f32_bits(g->v[i]));
    }

    return h;
}
