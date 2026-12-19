#include <stddef.h>
#include "glorp_shim.h"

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
