#include "wfa.h"
#include <wasm_simd128.h>

int32_t wfa_lcp_simd(const uint8_t *a, const uint8_t *b, int32_t max_len) {
    int32_t i = 0;
    while (i + 16 <= max_len) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t eq = wasm_i8x16_eq(va, vb);
        int32_t mask = wasm_i8x16_bitmask(eq);
        if (mask != 0xFFFF) {
            int32_t mismatch_bit = __builtin_ctz((uint32_t)(~mask & 0xFFFF));
            return i + mismatch_bit;
        }
        i += 16;
    }
    while (i < max_len && a[i] == b[i]) {
        i++;
    }
    return i;
}
