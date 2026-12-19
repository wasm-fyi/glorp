#include "rossby.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

static inline uint64_t f64_bits(double x) {
    uint64_t u = 0;
    __builtin_memcpy(&u, &x, sizeof(u));
    return u;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    rossby::RossbyModel *m = (rossby::RossbyModel *)glorp_malloc(sizeof(rossby::RossbyModel));
    m->step_count = 0;
    m->kinetic_energy = 0.0;
    m->enstrophy = 0.0;

    rossby::init_tables(*m);
    rossby::init_rossby_haurwitz_state(*m);
    /* Integrate 24 steps of 900s (6 hours global barotropic forecast) */
    rossby::run_simulation(*m, 24, 900.0);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, XXH64(m->zeta, sizeof(m->zeta), 0xB4700001ULL));
    h = glorp_fnv1a64_u64(h, XXH64(m->eta_grid, sizeof(m->eta_grid), 0xB4700002ULL));
    h = glorp_fnv1a64_u64(h, f64_bits(m->kinetic_energy));
    h = glorp_fnv1a64_u64(h, f64_bits(m->enstrophy));
    h = glorp_fnv1a64_u64(h, (uint64_t)m->step_count);

    glorp_free(m->fft_fwd);
    glorp_free(m->fft_inv);
    glorp_free(m);
    return h;
}
