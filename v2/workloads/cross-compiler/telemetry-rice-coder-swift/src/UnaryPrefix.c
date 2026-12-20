#include <stddef.h>

// A Rice code contributes a contiguous run of zero bits before its terminator.
void write_prefix_zeros(int *output, size_t count) {
    __builtin_memset(output, 0, count * sizeof *output);
}
