#include "bitstar.h"
#include "glorp_shim.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t digest = glorp_fnv1a64_init();

    for (int32_t scenario = 0; scenario < 3; scenario++) {
        glorp_heap_reset();
        uint64_t h = bitstar_solve_scenario(scenario);
        digest = glorp_fnv1a64_u64(digest, h);
    }

    return digest;
}
