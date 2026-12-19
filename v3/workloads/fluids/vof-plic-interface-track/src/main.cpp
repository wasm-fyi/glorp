#include "vof_types.hpp"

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

    VofGrid *grid = new VofGrid();
    VofDiagnostics diag_rk, diag_zal;

    uint64_t h = 0xcbf29ce484222325ULL;

    run_rider_kothe_vortex(grid, &diag_rk);
    h = XXH64(grid->c, sizeof(grid->c), h);
    h = XXH64(grid->planes, sizeof(grid->planes), h);
    h = XXH64(&diag_rk, sizeof(diag_rk), h);

    run_zalesak_disk(grid, &diag_zal);
    h = XXH64(grid->c, sizeof(grid->c), h);
    h = XXH64(grid->planes, sizeof(grid->planes), h);
    h = XXH64(&diag_zal, sizeof(diag_zal), h);

    delete grid;
    return h;
}
