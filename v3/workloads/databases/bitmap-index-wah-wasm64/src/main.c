#include "glorp_shim.h"
#include "index.h"

uint64_t benchmark(void) {
    glorp_heap_reset();

    TableBitmapIndex idx;
    if (!index_build(&idx)) {
        return 0xDEAD0000ULL;
    }
    uint64_t res = index_run_queries(&idx);
    index_destroy(&idx);
    return res;
}
