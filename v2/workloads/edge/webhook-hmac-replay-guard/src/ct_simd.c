#include "ct_simd.h"
#include <wasm_simd128.h>

int32_t ct_compare_32_simd(const uint8_t *a, const uint8_t *b) {
    v128_t a0 = wasm_v128_load(a);
    v128_t b0 = wasm_v128_load(b);
    v128_t a1 = wasm_v128_load(a + 16);
    v128_t b1 = wasm_v128_load(b + 16);
    v128_t diff = wasm_v128_or(wasm_v128_xor(a0, b0), wasm_v128_xor(a1, b1));
    int32_t any_nz = wasm_v128_any_true(diff);
    return 1 ^ any_nz;
}

int32_t ct_select_i32(int32_t cond, int32_t a, int32_t b) {
    uint32_t mask = (uint32_t)(-((int32_t)(cond != 0)));
    return (int32_t)(((uint32_t)a & mask) | ((uint32_t)b & ~mask));
}
