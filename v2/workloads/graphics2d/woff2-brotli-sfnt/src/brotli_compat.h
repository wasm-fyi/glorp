#ifndef BROTLI_COMPAT_H
#define BROTLI_COMPAT_H
#include <stdlib.h>
static inline _Noreturn void exit(int code) {
    (void)code;
    __builtin_trap();
}
#endif
