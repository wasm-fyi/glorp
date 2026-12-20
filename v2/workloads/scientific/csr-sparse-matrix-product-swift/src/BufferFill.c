#include <stddef.h>

void fill_buffer(void *destination, int byte, size_t bytes) {
    __builtin_memset(destination, byte, bytes);
}
