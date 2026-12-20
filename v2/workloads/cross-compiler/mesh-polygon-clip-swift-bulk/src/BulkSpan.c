#include <stddef.h>

void copy_words(int *output, const int *input, size_t words) {
    __builtin_memcpy(output, input, words * sizeof *output);
}
