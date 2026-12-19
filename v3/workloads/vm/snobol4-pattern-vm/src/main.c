#include <stdint.h>
#include "glorp_shim.h"
#include "snobol_vm.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_snobol_suite();
}
