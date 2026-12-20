#include "simd_page.h"
#include <wasm_simd128.h>
#include <string.h>

uint32_t bpt_lcp_simd(const uint8_t *a, const uint8_t *b, uint32_t max_len) {
    uint32_t i = 0;
    while (i + 16 <= max_len) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t neq = wasm_i8x16_ne(va, vb);
        int32_t mask = wasm_i8x16_bitmask(neq);
        if (mask != 0) {
            return i + (uint32_t)__builtin_ctz((uint32_t)mask);
        }
        i += 16;
    }
    while (i < max_len && a[i] == b[i]) {
        i++;
    }
    return i;
}

int32_t bpt_find_hint_simd(const uint32_t *hints, uint32_t count, uint32_t target_hint) {
    v128_t t = wasm_u32x4_splat(target_hint);
    uint32_t i = 0;
    while (i + 4 <= count) {
        v128_t hv = wasm_v128_load(hints + i);
        v128_t gt = wasm_u32x4_gt(hv, t);
        int32_t mask = wasm_i32x4_bitmask(gt);
        if (mask != 0) {
            return (int32_t)(i + (uint32_t)__builtin_ctz((uint32_t)mask));
        }
        i += 4;
    }
    while (i < count) {
        if (hints[i] > target_hint) return (int32_t)i;
        i++;
    }
    return (int32_t)count;
}

void bpt_memcpy(void *dst, const void *src, uint32_t n) {
    memcpy(dst, src, (size_t)n);
}

void bpt_memset(void *dst, uint8_t val, uint32_t n) {
    memset(dst, (int)val, (size_t)n);
}
