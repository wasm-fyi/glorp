#include "cht.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_dp_suites();
}
