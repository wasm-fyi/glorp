#include <stdint.h>

double sqrt(double x) {
    return __builtin_sqrt(x);
}

double fabs(double x) {
    return __builtin_fabs(x);
}

/* Freestanding 128-bit multiply helper for LLVM wasm64 umul.with.overflow lowering */
typedef unsigned __int128 u128_t;

u128_t __multi3(u128_t a, u128_t b) {
    uint64_t a0 = (uint32_t)a;
    uint64_t a1 = (uint32_t)(a >> 32);
    uint64_t a2 = (uint32_t)(a >> 64);
    uint64_t a3 = (uint32_t)(a >> 96);

    uint64_t b0 = (uint32_t)b;
    uint64_t b1 = (uint32_t)(b >> 32);
    uint64_t b2 = (uint32_t)(b >> 64);
    uint64_t b3 = (uint32_t)(b >> 96);

    u128_t r = (u128_t)(a0 * b0);
    r += ((u128_t)(a0 * b1) + (u128_t)(a1 * b0)) << 32;
    r += ((u128_t)(a0 * b2) + (u128_t)(a1 * b1) + (u128_t)(a2 * b0)) << 64;
    r += ((u128_t)(a0 * b3) + (u128_t)(a1 * b2) + (u128_t)(a2 * b1) + (u128_t)(a3 * b0)) << 96;
    return r;
}
