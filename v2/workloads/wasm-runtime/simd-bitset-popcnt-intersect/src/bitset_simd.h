#ifndef BITSET_SIMD_H
#define BITSET_SIMD_H

#include <stdint.h>

uint32_t simd_bitset_popcnt(const uint8_t *buf, int32_t n_bytes);
uint32_t simd_bitset_and_popcnt(const uint8_t *a, const uint8_t *b, uint8_t *dst, int32_t n_bytes);
uint32_t simd_bitset_or_popcnt(const uint8_t *a, const uint8_t *b, uint8_t *dst, int32_t n_bytes);
uint32_t simd_bitset_xor_popcnt(const uint8_t *a, const uint8_t *b, uint8_t *dst, int32_t n_bytes);
uint32_t simd_bitset_andnot_popcnt(const uint8_t *a, const uint8_t *b, uint8_t *dst, int32_t n_bytes);

#endif
