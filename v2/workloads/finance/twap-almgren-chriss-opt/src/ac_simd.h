#ifndef AC_SIMD_H
#define AC_SIMD_H

#include <stdint.h>

double ac_sum_sq_f64x2(const double *arr, int32_t count);
int32_t ac_quantize_shares_sat(double shares);

#endif
