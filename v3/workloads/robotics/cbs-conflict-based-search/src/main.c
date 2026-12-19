#include "cbs.h"
#include "glorp_shim.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t digest = glorp_fnv1a64_init();
    for (int s = 0; s < 3; s++) {
        glorp_heap_reset();
        digest = glorp_fnv1a64_u64(digest, cbs_solve_scenario(s));
    }
    return digest;
}
