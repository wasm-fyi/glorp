#include <stddef.h>

void compact_page_record(void *destination, const void *source, size_t bytes) {
    __builtin_memmove(destination, source, bytes);
}
