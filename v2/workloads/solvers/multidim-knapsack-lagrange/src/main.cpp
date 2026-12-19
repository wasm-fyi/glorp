#include "glorp_shim.h"
#include "mkp_types.hpp"

void *operator new(size_t size) {
    return glorp_malloc(size);
}

void *operator new[](size_t size) {
    return glorp_malloc(size);
}

void operator delete(void *ptr) noexcept {
    glorp_free(ptr);
}

void operator delete(void *ptr, size_t) noexcept {
    glorp_free(ptr);
}

void operator delete[](void *ptr) noexcept {
    glorp_free(ptr);
}

void operator delete[](void *ptr, size_t) noexcept {
    glorp_free(ptr);
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    return mkp::run_mkp_suite();
}
