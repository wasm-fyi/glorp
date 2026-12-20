#include <stddef.h>

void clear_histogram(int *data, size_t count) {
    __builtin_memset(data, 0, count * sizeof *data);
}
