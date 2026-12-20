#include <stddef.h>
void *memset(void *dst, int byte, size_t length) {
    return __builtin_memset(dst, byte, length);
}

void *memcpy(void *destination, const void *source, size_t length) {
    unsigned char *dst = destination;
    const unsigned char *src = source;
    for (size_t i = 0; i < length; ++i) dst[i] = src[i];
    return destination;
}
