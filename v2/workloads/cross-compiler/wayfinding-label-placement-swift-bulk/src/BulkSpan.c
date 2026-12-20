#include <stddef.h>

void clear_words(int *output, size_t words) {
    __builtin_memset(output, 0, words * sizeof *output);
}
