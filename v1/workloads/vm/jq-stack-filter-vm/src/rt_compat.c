#include <stdint.h>

__attribute__((used, noinline, optnone))
unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
    uint64_t a_lo = (uint64_t)a;
    uint64_t a_hi = (uint64_t)(a >> 64);
    uint64_t b_lo = (uint64_t)b;
    uint64_t b_hi = (uint64_t)(b >> 64);

    uint64_t al0 = a_lo & 0xffffffffULL;
    uint64_t al1 = a_lo >> 32;
    uint64_t bl0 = b_lo & 0xffffffffULL;
    uint64_t bl1 = b_lo >> 32;

    uint64_t p00 = al0 * bl0;
    uint64_t p01 = al0 * bl1;
    uint64_t p10 = al1 * bl0;
    uint64_t p11 = al1 * bl1;

    uint64_t mid = (p00 >> 32) + (p01 & 0xffffffffULL) + (p10 & 0xffffffffULL);
    uint64_t lo = (p00 & 0xffffffffULL) | (mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
    hi += a_lo * b_hi + a_hi * b_lo;
    return ((unsigned __int128)hi << 64) | lo;
}
