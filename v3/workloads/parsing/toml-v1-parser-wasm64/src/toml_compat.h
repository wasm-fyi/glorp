#ifndef TOML_COMPAT_H
#define TOML_COMPAT_H

#include <stddef.h>
#include <stdio.h>

#ifdef __cplusplus
extern "C" {
#endif

long long strtoll(const char *nptr, char **endptr, int base);
size_t fread(void *ptr, size_t size, size_t nmemb, FILE *stream);
int feof(FILE *stream);
int ferror(FILE *stream);
char *strerror(int errnum);

#ifdef __cplusplus
}
#endif

#endif
