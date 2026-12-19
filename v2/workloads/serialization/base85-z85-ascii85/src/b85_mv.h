#ifndef B85_MV_H
#define B85_MV_H
#include <stdint.h>
#include <stddef.h>

uint32_t b85_decode_quintuplet(uint8_t *chars, int8_t *lut, uint32_t *out_val);
void b85_copy_bytes(uint8_t *dst, uint8_t *src, size_t n);
#endif
