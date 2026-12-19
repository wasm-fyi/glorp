#include "coastal.h"
#include "glorp_shim.h"
#include "xxhash.h"
#include <stdint.h>

static inline uint64_t f64_bits(double x) {
    uint64_t u = 0;
    __builtin_memcpy(&u, &x, sizeof(u));
    return u;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    CoastalModel *m = (CoastalModel *)glorp_malloc(sizeof(CoastalModel));
    coastal_init_dem(m);
    coastal_run_epochs_tail(m, 0, 48);

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, XXH64(m->elev, sizeof(m->elev), 0xC0A57001ULL));
    h = glorp_fnv1a64_u64(h, XXH64(m->sediment, sizeof(m->sediment), 0xC0A57002ULL));
    h = glorp_fnv1a64_u64(h, XXH64(m->notch_depth, sizeof(m->notch_depth), 0xC0A57003ULL));
    h = glorp_fnv1a64_u64(h, m->cliff_slumps);
    h = glorp_fnv1a64_u64(h, f64_bits(m->total_eroded_vol));
    h = glorp_fnv1a64_u64(h, f64_bits(m->total_spit_vol));

    glorp_free(m);
    return h;
}
