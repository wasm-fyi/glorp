#include <stddef.h>

void commit_temperature_profile(void *current, const void *next, size_t bytes) {
    __builtin_memcpy(current, next, bytes);
}
