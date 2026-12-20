#include <stddef.h>

// PackBits literal spans are already bounds-checked by the Swift encoder.
void copy_literal_words(int *destination, const int *source, size_t count) {
    __builtin_memcpy(destination, source, count * sizeof *destination);
}
