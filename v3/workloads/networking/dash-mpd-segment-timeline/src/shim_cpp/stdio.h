#ifndef _SHIM_STDIO
#define _SHIM_STDIO
#include_next <stdio.h>
#ifdef __cplusplus
extern "C" {
#endif
static inline FILE *fopen(const char *, const char *) { return (FILE *)0; }
static inline int fclose(FILE *) { return -1; }
static inline int fseek(FILE *, long, int) { return -1; }
static inline long ftell(FILE *) { return -1; }
static inline size_t fread(void *, size_t, size_t, FILE *) { return 0; }
static inline size_t fwrite(const void *, size_t, size_t, FILE *) { return 0; }
static inline int fflush(FILE *) { return 0; }
static inline int ferror(FILE *) { return 0; }
#ifdef __cplusplus
}
#endif
#endif
