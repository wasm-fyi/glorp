#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

/* Freestanding wasm64 compiler-rt helper for 128-bit multiplication */
unsigned __int128 __multi3(unsigned __int128 a, unsigned __int128 b) {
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
    return ((unsigned __int128)hi << 64) | lo;
}

uint32_t simd_verify_eq(const uint8_t *a, const uint8_t *b, size_t len) {
    size_t i = 0;
    while (i + 16 <= len) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t eq = wasm_i8x16_eq(va, vb);
        if (wasm_i8x16_bitmask(eq) != 0xFFFF) {
            return 0u;
        }
        i += 16;
    }
    while (i < len) {
        if (a[i] != b[i]) return 0u;
        i++;
    }
    return 1u;
}

uint64_t simd_count_byte(const uint8_t *buf, size_t len, uint8_t target) {
    v128_t vt = wasm_i8x16_splat((int8_t)target);
    uint64_t total = 0;
    size_t i = 0;
    while (i + 16 <= len) {
        v128_t v = wasm_v128_load(buf + i);
        int32_t mask = wasm_i8x16_bitmask(wasm_i8x16_eq(v, vt));
        total += (uint64_t)__builtin_popcount((uint32_t)mask);
        i += 16;
    }
    while (i < len) {
        if (buf[i] == target) total++;
        i++;
    }
    return total;
}
