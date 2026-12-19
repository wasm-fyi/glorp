#include "hex_simd.h"

#pragma clang attribute push (__attribute__((target("simd128"))), apply_to = function)
#include <wasm_simd128.h>

void hex_encode_simd(const uint8_t *src, size_t len, uint8_t *dst, int32_t uppercase) {
    const v128_t lut_lower = wasm_i8x16_const(
        '0', '1', '2', '3', '4', '5', '6', '7',
        '8', '9', 'a', 'b', 'c', 'd', 'e', 'f'
    );
    const v128_t lut_upper = wasm_i8x16_const(
        '0', '1', '2', '3', '4', '5', '6', '7',
        '8', '9', 'A', 'B', 'C', 'D', 'E', 'F'
    );
    const v128_t lut = uppercase ? lut_upper : lut_lower;
    const v128_t mask = wasm_i8x16_splat(0x0F);

    size_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(src + i);
        v128_t hi = wasm_v128_and(wasm_u16x8_shr(v, 4), mask);
        v128_t lo = wasm_v128_and(v, mask);
        v128_t hex_hi = wasm_i8x16_swizzle(lut, hi);
        v128_t hex_lo = wasm_i8x16_swizzle(lut, lo);

        v128_t out0 = wasm_i8x16_shuffle(
            hex_hi, hex_lo,
            0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23
        );
        v128_t out1 = wasm_i8x16_shuffle(
            hex_hi, hex_lo,
            8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31
        );
        wasm_v128_store(dst + i * 2, out0);
        wasm_v128_store(dst + i * 2 + 16, out1);
    }

    const char *digits = uppercase ? "0123456789ABCDEF" : "0123456789abcdef";
    for (; i < len; ++i) {
        uint8_t b = src[i];
        dst[i * 2] = (uint8_t)digits[b >> 4];
        dst[i * 2 + 1] = (uint8_t)digits[b & 0x0F];
    }
}

static inline int32_t hex_char_val(uint8_t c) {
    if (c >= '0' && c <= '9') return (int32_t)(c - '0');
    if (c >= 'a' && c <= 'f') return (int32_t)(c - 'a' + 10);
    if (c >= 'A' && c <= 'F') return (int32_t)(c - 'A' + 10);
    return -1;
}

static inline v128_t decode_16_chars_simd(v128_t chars, int32_t *ok_out) {
    // Digit check: (chars - '0') <= 9 (unsigned)
    const v128_t c_zero = wasm_i8x16_splat('0');
    const v128_t c_nine = wasm_i8x16_splat(9);
    const v128_t c_a = wasm_i8x16_splat('a');
    const v128_t c_five = wasm_i8x16_splat(5);
    const v128_t c_lower_bit = wasm_i8x16_splat(0x20);
    const v128_t alpha_lut = wasm_i8x16_const(
        10, 11, 12, 13, 14, 15, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    );

    v128_t d_sub = wasm_i8x16_sub(chars, c_zero);
    v128_t d_ok = wasm_u8x16_le(d_sub, c_nine);

    v128_t lower = wasm_v128_or(chars, c_lower_bit);
    v128_t a_sub = wasm_i8x16_sub(lower, c_a);
    v128_t a_ok = wasm_u8x16_le(a_sub, c_five);

    v128_t valid = wasm_v128_or(d_ok, a_ok);
    if (wasm_i8x16_bitmask(valid) != 0xFFFF) {
        *ok_out = 0;
        return wasm_i8x16_splat(0);
    }

    // Swizzle alpha nibbles (10..15) for lanes in [0..5]
    v128_t a_nib = wasm_i8x16_swizzle(alpha_lut, a_sub);
    *ok_out = 1;
    return wasm_v128_bitselect(d_sub, a_nib, d_ok);
}

int32_t hex_decode_simd(const uint8_t *src, size_t hex_len, uint8_t *dst) {
    if ((hex_len & 1) != 0) return -1;

    size_t i = 0;
    size_t out_i = 0;
    for (; i + 32 <= hex_len; i += 32, out_i += 16) {
        v128_t c0 = wasm_v128_load(src + i);
        v128_t c1 = wasm_v128_load(src + i + 16);

        int32_t ok0 = 0, ok1 = 0;
        v128_t n0 = decode_16_chars_simd(c0, &ok0);
        v128_t n1 = decode_16_chars_simd(c1, &ok1);
        if (!ok0 || !ok1) return -1;

        // De-interleave high nibbles (even indices) and low nibbles (odd indices)
        v128_t hi = wasm_i8x16_shuffle(
            n0, n1,
            0, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 22, 24, 26, 28, 30
        );
        v128_t lo = wasm_i8x16_shuffle(
            n0, n1,
            1, 3, 5, 7, 9, 11, 13, 15, 17, 19, 21, 23, 25, 27, 29, 31
        );
        v128_t packed = wasm_v128_or(wasm_i8x16_shl(hi, 4), lo);
        wasm_v128_store(dst + out_i, packed);
    }

    for (; i < hex_len; i += 2, out_i++) {
        int32_t h = hex_char_val(src[i]);
        int32_t l = hex_char_val(src[i + 1]);
        if (h < 0 || l < 0) return -1;
        dst[out_i] = (uint8_t)((h << 4) | l);
    }
    return 0;
}

#pragma clang attribute pop
