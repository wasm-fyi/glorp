#ifndef SOFTFLOAT64_H
#define SOFTFLOAT64_H

#include <stdint.h>

#define SF64_QNAN 0x7FF8000000000000ULL

typedef struct {
    uint64_t sig;
    int32_t  exp;
    uint8_t  sign;
    uint8_t  is_zero;
    uint8_t  is_inf;
    uint8_t  is_nan;
} UnpackedF64;

uint64_t sf64_mul(uint64_t a, uint64_t b);
uint64_t sf64_div(uint64_t a, uint64_t b);
uint64_t sf64_sqrt(uint64_t a);

static inline uint64_t f64_to_bits(double v) {
    union { double d; uint64_t u; } x;
    x.d = v;
    return x.u;
}

static inline double bits_to_f64(uint64_t u) {
    union { double d; uint64_t u; } x;
    x.u = u;
    return x.d;
}

static inline int sf64_isnan_bits(uint64_t u) {
    return ((u & 0x7FF0000000000000ULL) == 0x7FF0000000000000ULL) &&
           ((u & 0x000FFFFFFFFFFFFFULL) != 0);
}

#endif
