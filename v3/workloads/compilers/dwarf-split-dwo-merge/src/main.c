#include "dwp_merge.h"
#include "glorp_shim.h"

uint32_t benchmark(void) {
    glorp_heap_reset();
    return run_dwarf_dwp_merge();
}
