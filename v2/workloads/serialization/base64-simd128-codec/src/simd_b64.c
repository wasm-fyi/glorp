#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

/*
 * Mula-Lemire vectorized Base64 / Base64URL encoder and decoder using Wasm simd128
 * i8x16.swizzle LUTs and strict invalid-character range verification.
 */

static inline v128_t b64_enc_lut_std(void) {
    /* Mapping index 0..13 -> ASCII offset:
     * 0..9:  '0'-52 = -4  (digits 52..61)
     * 10:    '+'-62 = -19
     * 11:    '/'-63 = -16
     * 12:    'a'-26 = +71 (lowercase 26..51)
     * 13:    'A'-0  = +65 (uppercase 0..25)
     */
    return wasm_i8x16_make(
        65, 71, -4, -4, -4, -4, -4, -4,
        -4, -4, -4, -4, -19, -16, 0, 0
    );
}

static inline v128_t b64_enc_lut_url(void) {
    /* Base64URL: 62 -> '-' (45 - 62 = -17), 63 -> '_' (95 - 63 = +32) */
    return wasm_i8x16_make(
        65, 71, -4, -4, -4, -4, -4, -4,
        -4, -4, -4, -4, -17, 32, 0, 0
    );
}

static inline v128_t b64_6bit_to_ascii(v128_t idx, int is_url) {
    /* Subtract 51 with unsigned saturation:
     * 0..51  -> 0
     * 52..61 -> 1..10
     * 62     -> 11
     * 63     -> 12
     */
    v128_t res = wasm_u8x16_sub_sat(idx, wasm_i8x16_splat(51));
    /* Distinguish 0..25 (add 1 -> 1? No: lt 26 gives 0xFF; add 13 if < 26? wait:
     * Better: map 0..25 -> lane 0 (offset +65), 26..51 -> lane 1 (offset +71),
     * 52..61 -> lanes 2..11 (offset -4), 62 -> lane 12, 63 -> lane 13.
     * For idx 0..51: u8x16_sub_sat(idx, 51) is 0.
     * For idx 52..63: u8x16_sub_sat(idx, 51) is 1..12, so +1 -> 2..13.
     * Wait: if idx < 26, (idx < 26) is -1, so sub(-1) gives +1, wait:
     * Let's do:
     *   t = u8x16_sub_sat(idx, 51)            // 0..51 -> 0; 52..61 -> 1..10; 62 -> 11; 63 -> 12
     *   t = wasm_i8x16_add(t, splat(1))       // 0..51 -> 1; 52..61 -> 2..11; 62 -> 12; 63 -> 13
     *   less26 = wasm_u8x16_lt(idx, splat(26)) // 0..25 -> 0xFF (-1); >=26 -> 0
     *   t = wasm_i8x16_add(t, less26)         // 0..25 -> 0; 26..51 -> 1; 52..63 -> 2..13
     */
    res = wasm_i8x16_add(res, wasm_i8x16_splat(1));
    v128_t less26 = wasm_u8x16_lt(idx, wasm_i8x16_splat(26));
    v128_t lut_idx = wasm_i8x16_add(res, less26);
    v128_t offsets = wasm_i8x16_swizzle(is_url ? b64_enc_lut_url() : b64_enc_lut_std(), lut_idx);
    return wasm_i8x16_add(idx, offsets);
}

size_t simd_b64_encode(const uint8_t *src, size_t len, uint8_t *dst, int is_url) {
    size_t i = 0;
    size_t o = 0;

    /* Byte-shuffle pattern: expand 12 bytes (4 x 3-byte groups) into 4 x 4-byte lanes
     * Each 3-byte group [b0, b1, b2] maps to [b1, b0, b2, b1] in LE so 32-bit lane is
     * (b1 << 24) | (b2 << 16) | (b0 << 8) | b1.
     */
    const v128_t shuf = wasm_i8x16_make(
        1, 0, 2, 1,
        4, 3, 5, 4,
        7, 6, 8, 7,
        10, 9, 11, 10
    );

    /* Keep 16 bytes readable safely for SIMD load (need len - i >= 16) */
    while (i + 16 <= len) {
        v128_t raw = wasm_v128_load(src + i);
        v128_t in = wasm_i8x16_swizzle(raw, shuf);

        /* Mula-Lemire 6-bit extraction using 16-bit multiplies */
        /* Group A (bits 23..18 -> byte 0, bits 11..6 -> byte 2):
         * In [b1, b0, b2, b1]:
         *   u16 lane 0 = (b0 << 8) | b1 -> bits 15..10 = b0[7:2], bits 9..4 = (b0[1:0]<<4)|b1[7:4]
         *   u16 lane 1 = (b1 << 8) | b2 -> bits 11..6 = (b1[3:0]<<2)|b2[7:6], bits 5..0 = b2[5:0]
         * Let's extract directly with 32-bit shifts/muls:
         *   t0 = in & 0x0FC0FC00
         *   t1 = wasm_u32x4_shr(t0, 10) ... wait: in 32-bit lane (b1<<24)|(b2<<16)|(b0<<8)|b1:
         *     char0 = b0 >> 2              (at bits 15..10 -> needs >> 10 into byte 0)
         *     char1 = ((b0&3)<<4)|(b1>>4)  (at bits 9..4   -> needs << 4 into byte 1, i.e. bits 13..8)
         *     char2 = ((b1&15)<<2)|(b2>>6) (at bits 27..22 -> needs >> 6 into byte 2, i.e. bits 21..16)
         *     char3 = b2 & 0x3F            (at bits 21..16 -> needs << 8 into byte 3, i.e. bits 29..24)
         */
        v128_t c0 = wasm_u32x4_shr(wasm_v128_and(in, wasm_i32x4_splat(0x0000FC00)), 10);
        v128_t c1 = wasm_i32x4_shl(wasm_v128_and(in, wasm_i32x4_splat(0x000003F0)), 4);
        v128_t c2 = wasm_u32x4_shr(wasm_v128_and(in, wasm_i32x4_splat(0x0FC00000)), 6);
        v128_t c3 = wasm_i32x4_shl(wasm_v128_and(in, wasm_i32x4_splat(0x003F0000)), 8);

        v128_t indices = wasm_v128_or(wasm_v128_or(c0, c1), wasm_v128_or(c2, c3));
        v128_t ascii = b64_6bit_to_ascii(indices, is_url);
        wasm_v128_store(dst + o, ascii);
        i += 12;
        o += 16;
    }

    /* Scalar tail */
    static const char std_alpha[65] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    static const char url_alpha[65] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";
    const char *alpha = is_url ? url_alpha : std_alpha;

    while (i + 3 <= len) {
        uint32_t v = ((uint32_t)src[i] << 16) | ((uint32_t)src[i + 1] << 8) | (uint32_t)src[i + 2];
        dst[o]     = (uint8_t)alpha[(v >> 18) & 63];
        dst[o + 1] = (uint8_t)alpha[(v >> 12) & 63];
        dst[o + 2] = (uint8_t)alpha[(v >> 6) & 63];
        dst[o + 3] = (uint8_t)alpha[v & 63];
        i += 3;
        o += 4;
    }

    size_t rem = len - i;
    if (rem == 1) {
        uint32_t v = (uint32_t)src[i];
        dst[o++] = (uint8_t)alpha[(v >> 2) & 63];
        dst[o++] = (uint8_t)alpha[(v & 3) << 4];
        if (!is_url) {
            dst[o++] = '=';
            dst[o++] = '=';
        }
    } else if (rem == 2) {
        uint32_t v = ((uint32_t)src[i] << 8) | (uint32_t)src[i + 1];
        dst[o++] = (uint8_t)alpha[(v >> 10) & 63];
        dst[o++] = (uint8_t)alpha[(v >> 4) & 63];
        dst[o++] = (uint8_t)alpha[(v & 15) << 2];
        if (!is_url) {
            dst[o++] = '=';
        }
    }
    return o;
}

/*
 * Mula-Lemire SIMD Base64 / Base64URL validator & decoder:
 * Uses i8x16.swizzle nibble LUTs to validate all 16 ASCII bytes in parallel
 * and map valid characters to 6-bit values, packing 16 -> 12 bytes.
 * Returns decoded length, or (size_t)-1 on invalid character / malformed padding.
 */
size_t simd_b64_decode(const uint8_t *src, size_t len, uint8_t *dst, int is_url) {
    /* Validate length & padding first */
    size_t pad = 0;
    if (!is_url) {
        if ((len & 3) != 0) return (size_t)-1;
        if (len >= 2 && src[len - 1] == '=') {
            pad = 1;
            if (src[len - 2] == '=') pad = 2;
        }
    } else {
        size_t mod4 = len & 3;
        if (mod4 == 1) return (size_t)-1;
        if (len >= 1 && src[len - 1] == '=') {
            /* Base64URL in this codec supports optional padding or unpadded */
            if ((len & 3) != 0) return (size_t)-1;
            pad = 1;
            if (len >= 2 && src[len - 2] == '=') pad = 2;
        }
    }

    size_t body_len = len - (pad > 0 ? 4 : 0);
    size_t i = 0;
    size_t o = 0;

    /*
     * Mula-Lemire 3-table validation:
     * Bit masks for high nibble (0..15):
     *   0x01: '0'..'9' (hi=3, lo=0..9)
     *   0x02: 'A'..'O', 'a'..'o' (hi=4,6, lo=1..15)
     *   0x04: 'P'..'Z', 'p'..'z' (hi=5,7, lo=0..10)
     *   0x08: '+' (0x2B: hi=2, lo=11)  [std only]
     *   0x10: '/' (0x2F: hi=2, lo=15)  [std only]
     *   0x20: '-' (0x2D: hi=2, lo=13)  [url only]
     *   0x40: '_' (0x5F: hi=5, lo=15)  [url only]
     * Note: bytes >= 0x80 have hi >= 8; i8x16.swizzle treats index >= 16 as 0,
     * which fails (hi_mask & lo_mask) == 0!
     * Wait: in Wasm i8x16.swizzle, if index >= 16 (unsigned!), result is 0!
     * So hi = u8x16_shr(v, 4) is ALWAYS in 0..15, so bytes >= 0x80 have hi in 8..15 -> hi_lut = 0!
     */
    const v128_t lo_lut_std = wasm_i8x16_make(
        0x01 | 0x04,               /* 0: '0', 'P', 'p' */
        0x01 | 0x02 | 0x04,        /* 1..9 */
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x02 | 0x04,               /* A (10): 'J','j','Z','z' */
        0x02 | 0x08,               /* B (11): 'K','k','+' */
        0x02,                      /* C (12): 'L','l' */
        0x02,                      /* D (13): 'M','m' */
        0x02,                      /* E (14): 'N','n' */
        0x02 | 0x10                /* F (15): 'O','o','/' */
    );
    const v128_t hi_lut_std = wasm_i8x16_make(
        0, 0, 0x08 | 0x10, 0x01, 0x02, 0x04, 0x02, 0x04,
        0, 0, 0, 0, 0, 0, 0, 0
    );

    const v128_t lo_lut_url = wasm_i8x16_make(
        0x01 | 0x04,               /* 0: '0', 'P', 'p' */
        0x01 | 0x02 | 0x04,        /* 1..9 */
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x01 | 0x02 | 0x04,
        0x02 | 0x04,               /* A (10): 'J','j','Z','z' */
        0x02,                      /* B (11): 'K','k' */
        0x02,                      /* C (12): 'L','l' */
        0x02 | 0x20,               /* D (13): 'M','m','-' */
        0x02,                      /* E (14): 'N','n' */
        0x02 | 0x40                /* F (15): 'O','o','_' */
    );
    const v128_t hi_lut_url = wasm_i8x16_make(
        0, 0, 0x20, 0x01, 0x02, 0x04 | 0x40, 0x02, 0x04,
        0, 0, 0, 0, 0, 0, 0, 0
    );

    /* Offset roll table indexed by high nibble (plus special for '/'=0x2F or '-'=0x2D, '_'=0x5F):
     * Wait: '+' (0x2B) -> +19 (43+19=62), '/' (0x2F) -> +16 (47+16=63)
     *       '0'..'9' (0x30..0x39) -> +4  (hi=3)
     *       'A'..'Z' (0x41..0x5A) -> -65 (hi=4,5)
     *       'a'..'z' (0x61..0x7A) -> -71 (hi=6,7)
     *       '-' (0x2D) -> +17 (45+17=62)
     *       '_' (0x5F) -> -32 (95-32=63)
     */
    const v128_t roll_std = wasm_i8x16_make(
        0, 0, 19, 4, -65, -65, -71, -71,
        0, 0, 0, 0, 0, 0, 0, 0
    );
    const v128_t roll_url = wasm_i8x16_make(
        0, 0, 17, 4, -65, -65, -71, -71,
        0, 0, 0, 0, 0, 0, 0, 0
    );

    const v128_t lo_lut = is_url ? lo_lut_url : lo_lut_std;
    const v128_t hi_lut = is_url ? hi_lut_url : hi_lut_std;
    const v128_t roll_lut = is_url ? roll_url : roll_std;

    /* Pack 16 valid 6-bit bytes [c0,c1,c2,c3, ...] into 12 output bytes [b0,b1,b2, ...] */
    const v128_t pack_shuf = wasm_i8x16_make(
        2, 1, 0, 6,
        5, 4, 10, 9,
        8, 14, 13, 12,
        -1, -1, -1, -1
    );

    while (i + 16 <= body_len && o + 16 <= (len * 3) / 4 + 16) {
        v128_t v = wasm_v128_load(src + i);
        v128_t hi = wasm_u8x16_shr(v, 4);
        v128_t lo = wasm_v128_and(v, wasm_i8x16_splat(0x0F));

        v128_t hit = wasm_v128_and(
            wasm_i8x16_swizzle(lo_lut, lo),
            wasm_i8x16_swizzle(hi_lut, hi)
        );
        v128_t invalid = wasm_i8x16_eq(hit, wasm_i8x16_splat(0));
        if (wasm_v128_any_true(invalid)) {
            return (size_t)-1;
        }

        v128_t shift = wasm_i8x16_swizzle(roll_lut, hi);
        if (!is_url) {
            /* '/' (0x2F) needs +16 instead of +19 (diff = -3) */
            v128_t is_slash = wasm_i8x16_eq(v, wasm_i8x16_splat('/'));
            shift = wasm_i8x16_add(shift, wasm_v128_and(is_slash, wasm_i8x16_splat(-3)));
        } else {
            /* '_' (0x5F) needs -32 instead of -65 (diff = +33) */
            v128_t is_under = wasm_i8x16_eq(v, wasm_i8x16_splat('_'));
            shift = wasm_i8x16_add(shift, wasm_v128_and(is_under, wasm_i8x16_splat(33)));
        }
        v128_t idx = wasm_i8x16_add(v, shift);

        /* Pack 4x 6-bit bytes [c0, c1, c2, c3] -> 3 bytes [b2, b1, b0] */
        v128_t c0_u16 = wasm_v128_and(idx, wasm_i16x8_splat(0x003F));
        v128_t c1_u16 = wasm_u16x8_shr(idx, 8);
        v128_t merged_01 = wasm_v128_or(wasm_i16x8_shl(c0_u16, 6), c1_u16);
        v128_t even_u32 = wasm_v128_and(merged_01, wasm_i32x4_splat(0x00000FFF));
        v128_t odd_u32  = wasm_u32x4_shr(merged_01, 16);
        v128_t packed24 = wasm_v128_or(wasm_i32x4_shl(even_u32, 12), odd_u32);
        v128_t out_bytes = wasm_i8x16_swizzle(packed24, pack_shuf);
        /* Store 12 bytes (safe because caller guarantees +16 slack or exact 12-byte stores) */
        uint64_t lo8 = (uint64_t)wasm_i64x2_extract_lane(out_bytes, 0);
        uint32_t hi4 = (uint32_t)wasm_i32x4_extract_lane(out_bytes, 2);
        __builtin_memcpy(dst + o, &lo8, 8);
        __builtin_memcpy(dst + o + 8, &hi4, 4);

        i += 16;
        o += 12;
    }

    /* Scalar tail */
    while (i + 4 <= body_len) {
        uint32_t acc = 0;
        for (int k = 0; k < 4; k++) {
            uint8_t c = src[i + k];
            int val = -1;
            if (c >= 'A' && c <= 'Z') val = c - 'A';
            else if (c >= 'a' && c <= 'z') val = c - 'a' + 26;
            else if (c >= '0' && c <= '9') val = c - '0' + 52;
            else if (!is_url && c == '+') val = 62;
            else if (!is_url && c == '/') val = 63;
            else if (is_url && c == '-') val = 62;
            else if (is_url && c == '_') val = 63;
            if (val < 0) return (size_t)-1;
            acc = (acc << 6) | (uint32_t)val;
        }
        dst[o++] = (uint8_t)((acc >> 16) & 0xFF);
        dst[o++] = (uint8_t)((acc >> 8) & 0xFF);
        dst[o++] = (uint8_t)(acc & 0xFF);
        i += 4;
    }

    /* Handle final padded or unpadded quantum */
    size_t rem = len - i;
    if (rem > 0) {
        if (rem == 1) return (size_t)-1;
        uint32_t vals[4] = {0, 0, 0, 0};
        size_t data_chars = rem - pad;
        if (data_chars < 2) return (size_t)-1;
        for (size_t k = 0; k < data_chars; k++) {
            uint8_t c = src[i + k];
            int val = -1;
            if (c >= 'A' && c <= 'Z') val = c - 'A';
            else if (c >= 'a' && c <= 'z') val = c - 'a' + 26;
            else if (c >= '0' && c <= '9') val = c - '0' + 52;
            else if (!is_url && c == '+') val = 62;
            else if (!is_url && c == '/') val = 63;
            else if (is_url && c == '-') val = 62;
            else if (is_url && c == '_') val = 63;
            if (val < 0) return (size_t)-1;
            vals[k] = (uint32_t)val;
        }
        for (size_t k = data_chars; k < rem; k++) {
            if (src[i + k] != '=') return (size_t)-1;
        }
        /* Reject non-zero unused trailing bits (strict RFC 4648 canonical check) */
        if (data_chars == 2) {
            if ((vals[1] & 0x0F) != 0) return (size_t)-1;
            dst[o++] = (uint8_t)((vals[0] << 2) | (vals[1] >> 4));
        } else if (data_chars == 3) {
            if ((vals[2] & 0x03) != 0) return (size_t)-1;
            dst[o++] = (uint8_t)((vals[0] << 2) | (vals[1] >> 4));
            dst[o++] = (uint8_t)(((vals[1] & 0x0F) << 4) | (vals[2] >> 2));
        } else {
            return (size_t)-1;
        }
    }
    return o;
}
