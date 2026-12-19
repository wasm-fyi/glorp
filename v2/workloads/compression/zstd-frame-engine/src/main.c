#include "glorp_shim.h"
#include "engine.h"

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    return run_zstd_frame_pipeline();
}
