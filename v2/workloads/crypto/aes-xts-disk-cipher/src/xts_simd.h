#ifndef XTS_SIMD_H
#define XTS_SIMD_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

static inline void xts_xor16(uint8_t *dst, const uint8_t *a, const uint8_t *b) {
    v128_t va = wasm_v128_load(a);
    v128_t vb = wasm_v128_load(b);
    wasm_v128_store(dst, wasm_v128_xor(va, vb));
}

static inline void xts_gf128_mul_alpha(uint8_t *tweak) {
    v128_t t = wasm_v128_load(tweak);
    v128_t carries = wasm_i64x2_shr(t, 63);
    v128_t swapped = wasm_i64x2_shuffle(carries, carries, 1, 0);
    v128_t poly = wasm_i64x2_const(0x87LL, 1LL);
    v128_t mask = wasm_v128_and(swapped, poly);
    v128_t next = wasm_v128_xor(wasm_i64x2_shl(t, 1), mask);
    wasm_v128_store(tweak, next);
}

static inline void xts_bulk_copy(void *dst, const void *src, size_t n) {
    __builtin_memcpy(dst, src, n);
}

#endif
