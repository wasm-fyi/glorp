#ifndef _GLORP_COMPAT_STDLIB_H
#define _GLORP_COMPAT_STDLIB_H

#include_next <stdlib.h>

#ifdef __cplusplus
extern "C" {
#endif

long long strtoll(const char *nptr, char **endptr, int base);

#ifdef __cplusplus
}
#endif

#endif
