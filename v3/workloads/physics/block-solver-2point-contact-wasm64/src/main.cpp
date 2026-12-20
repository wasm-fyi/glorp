#include "block_solver.hpp"
#include "glorp_shim.h"

void* operator new(size_t size) { return glorp_malloc(size); }
void operator delete(void* ptr) noexcept { glorp_free(ptr); }

extern "C" uint64_t benchmark() {
    glorp_heap_reset();
    return runBlockSolverScene();
}
