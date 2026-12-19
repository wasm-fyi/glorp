#include "glorp_shim.h"
#include "dispatch_bench.hpp"

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    return ic::run_megamorphic_workload();
}
