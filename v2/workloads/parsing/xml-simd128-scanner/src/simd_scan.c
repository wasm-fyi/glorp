#include <wasm_simd128.h>
#include <stdint.h>

// Stage-1 SIMD128 structural delimiter scanner for '<', '>', '&'.
// Records offset and delimiter byte in ascending order.
uint32_t xml_simd_scan_structural(
    const uint8_t *src,
    uint32_t len,
    uint32_t *out_pos,
    uint8_t *out_ch,
    uint32_t max_hits
) {
    const v128_t v_lt  = wasm_i8x16_splat('<');
    const v128_t v_gt  = wasm_i8x16_splat('>');
    const v128_t v_amp = wasm_i8x16_splat('&');

    uint32_t hits = 0;
    uint32_t i = 0;

    while (i + 16 <= len) {
        v128_t chunk = wasm_v128_load(src + i);
        v128_t m_lt  = wasm_i8x16_eq(chunk, v_lt);
        v128_t m_gt  = wasm_i8x16_eq(chunk, v_gt);
        v128_t m_amp = wasm_i8x16_eq(chunk, v_amp);
        v128_t m_any = wasm_v128_or(wasm_v128_or(m_lt, m_gt), m_amp);
        uint32_t mask = (uint32_t)wasm_i8x16_bitmask(m_any);

        while (mask != 0 && hits < max_hits) {
            uint32_t lane = (uint32_t)__builtin_ctz(mask);
            mask &= mask - 1u;
            uint32_t pos = i + lane;
            out_pos[hits] = pos;
            out_ch[hits] = src[pos];
            hits++;
        }
        i += 16;
    }

    while (i < len && hits < max_hits) {
        uint8_t c = src[i];
        if (c == '<' || c == '>' || c == '&') {
            out_pos[hits] = i;
            out_ch[hits] = c;
            hits++;
        }
        i++;
    }
    return hits;
}

uint32_t xml_simd_has_amp(const uint8_t *src, uint32_t len) {
    const v128_t v_amp = wasm_i8x16_splat('&');
    uint32_t i = 0;
    while (i + 16 <= len) {
        v128_t chunk = wasm_v128_load(src + i);
        if (wasm_i8x16_bitmask(wasm_i8x16_eq(chunk, v_amp)) != 0) return 1;
        i += 16;
    }
    while (i < len) {
        if (src[i] == '&') return 1;
        i++;
    }
    return 0;
}

void xml_bulk_copy(uint8_t *dst, const uint8_t *src, uint32_t len) {
    __builtin_memcpy(dst, src, len);
}

void *memcpy(void *dst, const void *src, unsigned long n) {
    uint8_t *d = (uint8_t *)dst;
    const uint8_t *s = (const uint8_t *)src;
    for (unsigned long i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void *memset(void *dst, int c, unsigned long n) {
    uint8_t *d = (uint8_t *)dst;
    uint8_t v = (uint8_t)c;
    for (unsigned long i = 0; i < n; i++) d[i] = v;
    return dst;
}
