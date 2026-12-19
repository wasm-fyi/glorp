#ifndef BITONIC_SIMD_HPP
#define BITONIC_SIMD_HPP

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

v128_t simd_sort4_i32x4(v128_t v);
void simd_bitonic_merge_sorted4(v128_t a, v128_t b, v128_t *out_lo, v128_t *out_hi);
void simd_bitonic_sort_tile16(int32_t *arr);
void simd_bitonic_sort_array(int32_t *arr, size_t n);

#endif
