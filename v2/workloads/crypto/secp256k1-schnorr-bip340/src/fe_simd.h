#ifndef GLORP_FE_SIMD_H
#define GLORP_FE_SIMD_H

#include <stdint.h>

void fe_5x52_mul(uint64_t *r, const uint64_t *a, const uint64_t *b);
void fe_5x52_sqr(uint64_t *r, const uint64_t *a);
void simd_xor32(uint8_t *out, const uint8_t *a, const uint8_t *b);
void simd_cmov64(uint64_t *dst, const uint64_t *src, uint32_t flag, uint32_t count);
void mul_256x256_512(uint64_t *out8, const uint64_t *a4, const uint64_t *b4);

typedef struct {
    uint64_t k1_lo;
    uint64_t k1_hi;
    uint64_t k2_lo;
    uint64_t k2_hi;
    uint32_t neg1;
    uint32_t neg2;
} GlvSplitRes;

GlvSplitRes sc_glv_split_c(const uint64_t *k4);

#endif
