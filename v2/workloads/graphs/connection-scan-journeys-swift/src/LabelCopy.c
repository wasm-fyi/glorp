#include <stddef.h>

void copy_table(int *destination, const int *source, size_t count) {
    __builtin_memcpy(destination, source, count * sizeof *destination);
}
