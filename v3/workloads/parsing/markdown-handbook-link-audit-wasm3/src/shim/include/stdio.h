#ifndef _GLORP_STDIO_H
#define _GLORP_STDIO_H
#include <stddef.h>
#include <stdarg.h>
#define EOF (-1)
#define SEEK_SET 0
#define SEEK_CUR 1
#define SEEK_END 2
typedef struct _GLORP_FILE { int dummy; } FILE;
#ifdef __cplusplus
extern "C" {
#endif
extern FILE *stderr;
size_t fread(void *, size_t, size_t, FILE *);
int fprintf(FILE *, const char *, ...);
int snprintf(char *str, size_t size, const char *fmt, ...);
int vsnprintf(char *str, size_t size, const char *fmt, va_list ap);
int sprintf(char *str, const char *fmt, ...);
int sscanf(const char *str, const char *fmt, ...);
#ifdef __cplusplus
}
#endif
#endif
