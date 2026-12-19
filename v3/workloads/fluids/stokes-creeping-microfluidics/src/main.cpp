#include "stokes_types.hpp"

namespace std {
[[noreturn]] void terminate() noexcept { __builtin_trap(); }
}

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    slab_reset();

    StokesGrid *grid = new StokesGrid();
    Droplet *drops = new Droplet[NUM_DROPLETS];
    DropletStats stats;

    build_microfluidic_tjunction(grid);

    // Phase 1: Neutral creeping T-junction flow
    configure_sorting_phase(grid, 1);
    solve_stokes_uzawa(grid, 40, 8, 0.012f);
    snapshot_phase_to_slab(grid, 1);

    // Phase 2: Actuated dielectrophoretic & side-pressure droplet sorting flow
    configure_sorting_phase(grid, 2);
    solve_stokes_uzawa(grid, 35, 8, 0.012f);
    snapshot_phase_to_slab(grid, 2);

    // Advect droplets across Phase 1 + Phase 2 slabs
    advect_and_sort_droplets(grid, drops, &stats);

    uint64_t h = XXH64(grid->u, sizeof(grid->u), 0x9e3779b97f4a7c15ULL);
    h = XXH64(grid->v, sizeof(grid->v), h);
    h = XXH64(grid->p, sizeof(grid->p), h);
    h = XXH64(drops, (size_t)NUM_DROPLETS * sizeof(Droplet), h);
    h = XXH64(&stats, sizeof(stats), h);
    h ^= slabs_digest();

    delete[] drops;
    delete grid;
    return h;
}
