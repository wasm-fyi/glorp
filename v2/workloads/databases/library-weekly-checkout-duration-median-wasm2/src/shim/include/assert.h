#ifndef _GLORP_ASSERT_H
#define _GLORP_ASSERT_H
#ifdef NDEBUG
#define assert(expr) ((void)0)
#else
#ifdef __cplusplus
extern "C"
#endif
void __assert_fail(const char *e, const char *f, unsigned l, const char *fn);
#define assert(expr) ((expr) ? (void)0 : __assert_fail(#expr, __FILE__, __LINE__, __func__))
#endif
#endif
