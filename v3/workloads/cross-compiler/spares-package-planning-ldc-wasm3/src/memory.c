#include <stddef.h>

void *memset(void *buffer, int byte, size_t length) {
    unsigned char *dst = buffer;
    for (size_t i = 0; i < length; ++i) dst[i] = (unsigned char) byte;
    return buffer;
}

void *memcpy(void *destination, const void *source, size_t length) {
    unsigned char *dst = destination;
    const unsigned char *src = source;
    for (size_t i = 0; i < length; ++i) dst[i] = src[i];
    return destination;
}
