#include "surface.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_exotics_suite(glorp_fnv1a64_init());
}
