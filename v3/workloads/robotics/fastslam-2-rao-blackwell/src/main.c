#include "fastslam.h"
#include "glorp_shim.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    uint64_t digest = glorp_fnv1a64_init();
    for (int r = 0; r < 2; r++) {
        glorp_heap_reset();
        digest = glorp_fnv1a64_u64(digest, run_fastslam2_dataset(r));
    }
    return digest;
}
