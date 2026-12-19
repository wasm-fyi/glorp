#include "gm_compiler.hpp"
#include "glorp_shim.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    uint32_t fail_mask = 0;
    uint64_t acc = gm::run_gmachine_suite(fail_mask);
    if (fail_mask != 0) {
        return 0xBAD0000000000000ULL | fail_mask;
    }
    return acc;
}
