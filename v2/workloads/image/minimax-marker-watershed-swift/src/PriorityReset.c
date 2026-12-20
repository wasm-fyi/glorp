#include <stddef.h>

void reset_priority_heads(void *destination, size_t count) {
    __builtin_memset(destination, -1, count);
}
