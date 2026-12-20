#include "programs.hpp"
#include "glorp_shim.h"

static jqvm::JqVM g_vm;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t h = glorp_fnv1a64_init();

    uint64_t r1 = jqvm::run_orders_pipeline(g_vm);
    if (r1 == 0ULL) return 0xDEAD0001ULL;
    h = glorp_fnv1a64_u64(h, r1);

    uint64_t r2 = jqvm::run_matrix_backtrack_pipeline(g_vm);
    if (r2 == 0ULL) return 0xDEAD0002ULL;
    h = glorp_fnv1a64_u64(h, r2);

    uint64_t r3 = jqvm::run_recursive_descent_pipeline(g_vm);
    if (r3 == 0ULL) return 0xDEAD0003ULL;
    h = glorp_fnv1a64_u64(h, r3);

    return h;
}
