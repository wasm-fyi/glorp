#ifndef TE_COMPAT_H
#define TE_COMPAT_H

#include <math.h>
#include <stdio.h>

#ifdef __cplusplus
extern "C" {
#endif

double acos(double x);
double asin(double x);
double cosh(double x);
double sinh(double x);
double tanh(double x);
double log10(double x);
int printf(const char *fmt, ...);

#ifdef __cplusplus
}
#endif

#endif
