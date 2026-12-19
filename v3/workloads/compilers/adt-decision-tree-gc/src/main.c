#include "pattern.h"
#include "glorp_shim.h"

uint32_t benchmark(void) {
    glorp_heap_reset();
    return compile_and_eval_adt_trees();
}
