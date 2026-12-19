#include "ir.hpp"
#include "glorp_shim.h"

extern "C" uint32_t benchmark(void) {
    glorp_heap_reset();
    return cc::run_closure_conversion_pass();
}
