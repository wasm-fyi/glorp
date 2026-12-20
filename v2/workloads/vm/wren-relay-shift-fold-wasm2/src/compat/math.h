#ifndef _GLORP_COMPAT_MATH_H
#define _GLORP_COMPAT_MATH_H

#include_next <math.h>

#ifdef __cplusplus
extern "C" {
#endif

double round(double x);
double cbrt(double x);
double log2(double x);
double asin(double x);
double acos(double x);
double modf(double x, double *iptr);
double fmin(double x, double y);
double fmax(double x, double y);

#ifdef __cplusplus
}
#endif

#endif
