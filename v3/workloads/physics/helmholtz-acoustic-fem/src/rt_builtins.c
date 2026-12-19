#include <stdint.h>

typedef unsigned __int128 u128;

static inline u128 mul64_128(uint64_t a, uint64_t b) {
    uint64_t a0 = a & 0xFFFFFFFFULL, a1 = a >> 32;
    uint64_t b0 = b & 0xFFFFFFFFULL, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    return (((u128)hi) << 64) | (u128)lo;
}

u128 __multi3(u128 a, u128 b) {
    uint64_t alo = (uint64_t)a;
    uint64_t ahi = (uint64_t)(a >> 64);
    uint64_t blo = (uint64_t)b;
    uint64_t bhi = (uint64_t)(b >> 64);
    u128 r = mul64_128(alo, blo);
    r += ((u128)(alo * bhi + ahi * blo)) << 64;
    return r;
}
