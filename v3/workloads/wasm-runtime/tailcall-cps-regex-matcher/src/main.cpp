#include "cps_regex.hpp"
#include "glorp_shim.h"

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_corpus_benchmark();
}
