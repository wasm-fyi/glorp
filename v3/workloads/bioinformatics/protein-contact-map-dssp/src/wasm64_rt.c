#include <stdint.h>

typedef unsigned __int128 u128_t;

u128_t __multi3(u128_t a, u128_t b) {
    uint64_t al = (uint64_t)a;
    uint64_t ah = (uint64_t)(a >> 64);
    uint64_t bl = (uint64_t)b;
    uint64_t bh = (uint64_t)(b >> 64);

    uint64_t a0 = al & 0xFFFFFFFFULL, a1 = al >> 32;
    uint64_t b0 = bl & 0xFFFFFFFFULL, b1 = bl >> 32;

    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;

    uint64_t mid = (p00 >> 32) + (p01 & 0xFFFFFFFFULL) + (p10 & 0xFFFFFFFFULL);
    uint64_t lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32) + al * bh + ah * bl;

    return ((u128_t)hi << 64) | (u128_t)lo;
}
