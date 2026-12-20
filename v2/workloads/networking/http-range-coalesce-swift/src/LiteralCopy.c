#include <stddef.h>

void shift_range_suffix(void *storage, size_t bytes) {
    size_t *first = storage;
    __builtin_memmove(first + 1, first, bytes);
}
