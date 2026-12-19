#include "chomp.h"
#include "glorp_shim.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t digest = glorp_fnv1a64_init();
    for (int scene = 0; scene < 3; scene++) {
        glorp_heap_reset();
        digest = glorp_fnv1a64_u64(digest, chomp_solve_scenario(scene));
    }
    return digest;
}
