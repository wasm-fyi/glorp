#include <stddef.h>

void zero_component(void *destination, size_t bytes) {
    __builtin_memset(destination, 0, bytes);
}
