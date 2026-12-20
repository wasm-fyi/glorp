#include <stddef.h>

void copy_document_run(void *output, const void *input, size_t words) {
    __builtin_memcpy(output, input, words * sizeof(int));
}
