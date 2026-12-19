#include "frontier.h"
#include "glorp_shim.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t digest = glorp_fnv1a64_init();
    for (int m = 0; m < 2; m++) {
        glorp_heap_reset();
        digest = glorp_fnv1a64_u64(digest, run_frontier_exploration(m));
    }
    return digest;
}
