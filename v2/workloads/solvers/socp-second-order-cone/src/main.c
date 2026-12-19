#include "glorp_shim.h"
#include "socp_types.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    return socp_run_suite();
}
