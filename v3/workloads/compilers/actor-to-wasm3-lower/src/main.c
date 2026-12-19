#include "actor_ir.h"
#include "glorp_shim.h"

uint32_t benchmark(void) {
    glorp_heap_reset();
    return actor_compile_and_run();
}
