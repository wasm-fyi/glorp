#include <stddef.h>

void fill_bytes(void *destination, int value, size_t count) {
    __builtin_memset(destination, value, count);
}
