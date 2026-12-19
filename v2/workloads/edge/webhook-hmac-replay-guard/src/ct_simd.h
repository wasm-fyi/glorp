#ifndef CT_SIMD_H
#define CT_SIMD_H

#include <stdint.h>

int32_t ct_compare_32_simd(const uint8_t *a, const uint8_t *b);
int32_t ct_select_i32(int32_t cond, int32_t a, int32_t b);

#endif
