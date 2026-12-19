#ifndef HEX_SIMD_H
#define HEX_SIMD_H

#include <stddef.h>
#include <stdint.h>

void hex_encode_simd(const uint8_t *src, size_t len, uint8_t *dst, int32_t uppercase);
int32_t hex_decode_simd(const uint8_t *src, size_t hex_len, uint8_t *dst);

#endif
