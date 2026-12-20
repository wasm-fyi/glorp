#include "magic_sets.h"
#include "glorp_shim.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_datalog_magic_sets();
}
