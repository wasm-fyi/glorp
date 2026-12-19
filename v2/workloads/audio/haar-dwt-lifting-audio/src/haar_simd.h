#ifndef HAAR_SIMD_H
#define HAAR_SIMD_H

#include <stdint.h>

void haar_unpack_i16_to_i32(const int16_t *src, int32_t *dst, int count);
void haar_lift_fwd_level(int32_t *buf, int32_t *scratch_odd, int half_n);
void haar_lift_inv_level(int32_t *buf, int32_t *scratch_odd, int half_n);

#endif
