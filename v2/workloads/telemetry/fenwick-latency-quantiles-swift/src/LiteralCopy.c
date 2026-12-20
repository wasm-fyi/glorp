#include <stddef.h>

void clear_working_prefix(void *storage, size_t bytes) {
    __builtin_memset(storage, 0, bytes);
}
