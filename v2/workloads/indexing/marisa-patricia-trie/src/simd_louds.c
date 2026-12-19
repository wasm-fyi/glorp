#include <stdint.h>
#include <wasm_simd128.h>

/*
 * SIMD128 byte-popcount across `word_count` uint64 words (multiple of 8).
 */
uint32_t marisa_simd_popcount(const uint64_t *words, uint32_t word_count) {
    const uint8_t *bytes = (const uint8_t *)words;
    uint32_t nbytes = word_count * 8u;
    uint32_t total = 0;
    uint32_t i = 0;
    for (; i + 16u <= nbytes; i += 16u) {
        v128_t v = wasm_v128_load(bytes + i);
        v128_t pop = wasm_i8x16_popcnt(v);
        v128_t sum16 = wasm_u16x8_extadd_pairwise_u8x16(pop);
        v128_t sum32 = wasm_u32x4_extadd_pairwise_u16x8(sum16);
        total += (uint32_t)wasm_u32x4_extract_lane(sum32, 0) +
                 (uint32_t)wasm_u32x4_extract_lane(sum32, 1) +
                 (uint32_t)wasm_u32x4_extract_lane(sum32, 2) +
                 (uint32_t)wasm_u32x4_extract_lane(sum32, 3);
    }
    for (; i < nbytes; i++) {
        total += (uint32_t)__builtin_popcount((unsigned)bytes[i]);
    }
    return total;
}

/*
 * SIMD128 longest-common-prefix length between two byte buffers.
 */
uint32_t marisa_simd_lcp(const uint8_t *a, uint32_t alen, const uint8_t *b, uint32_t blen) {
    uint32_t minlen = (alen < blen) ? alen : blen;
    uint32_t i = 0;
    while (i + 16u <= minlen) {
        v128_t va = wasm_v128_load(a + i);
        v128_t vb = wasm_v128_load(b + i);
        v128_t eq = wasm_i8x16_eq(va, vb);
        uint32_t mask = (uint32_t)wasm_i8x16_bitmask(eq);
        if (mask != 0xFFFFu) {
            uint32_t diff = (~mask) & 0xFFFFu;
            return i + (uint32_t)__builtin_ctz(diff);
        }
        i += 16u;
    }
    while (i < minlen && a[i] == b[i]) {
        i++;
    }
    return i;
}
