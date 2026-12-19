#ifndef RADIX_SORT_HPP
#define RADIX_SORT_HPP

#include <stddef.h>
#include <stdint.h>

void signext_unpack_i16_to_i32_simd(const int16_t *src, int32_t *dst, size_t n);
void radix_sort_4bit_lsd_i32(int32_t *arr, int32_t *scratch, size_t n);

#endif
