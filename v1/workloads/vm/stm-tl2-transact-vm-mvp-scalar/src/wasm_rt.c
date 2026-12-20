#include <stddef.h>
#include <stdint.h>

void* memcpy(void* dst, const void* src, size_t n) {
    return __builtin_memcpy(dst, src, n);
}

void* memmove(void* dst, const void* src, size_t n) {
    return __builtin_memmove(dst, src, n);
}

void* memset(void* dst, int c, size_t n) {
    return __builtin_memset(dst, c, n);
}
