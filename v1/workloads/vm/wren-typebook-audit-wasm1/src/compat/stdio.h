#ifndef _GLORP_COMPAT_STDIO_H
#define _GLORP_COMPAT_STDIO_H

#include_next <stdio.h>

#ifdef __cplusplus
extern "C" {
#endif

int vsprintf(char *str, const char *fmt, va_list ap);
int printf(const char *fmt, ...);

#ifdef __cplusplus
}
#endif

#endif
