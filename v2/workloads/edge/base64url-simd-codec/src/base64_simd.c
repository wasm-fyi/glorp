#include "base64_simd.h"
#include <wasm_simd128.h>

static const char B64_STD_ALPHA[65] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static const char B64_URL_ALPHA[65] =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_";

static inline int decode_char_scalar(uint8_t c, b64_mode_t mode) {
    if (c >= 'A' && c <= 'Z') return (int)(c - 'A');
    if (c >= 'a' && c <= 'z') return (int)(c - 'a' + 26);
    if (c >= '0' && c <= '9') return (int)(c - '0' + 52);
    if (mode == B64_MODE_STD_PADDED) {
        if (c == '+') return 62;
        if (c == '/') return 63;
    } else {
        if (c == '-') return 62;
        if (c == '_') return 63;
    }
    return -1;
}

size_t b64_encoded_len(size_t src_len, b64_mode_t mode) {
    if (mode == B64_MODE_URL_UNPADDED) {
        size_t full = (src_len / 3) * 4;
        size_t rem = src_len % 3;
        return full + (rem == 0 ? 0 : rem + 1);
    }
    return ((src_len + 2) / 3) * 4;
}

size_t b64_encode_simd(const uint8_t *src, size_t src_len, uint8_t *dst, b64_mode_t mode) {
    const char *alpha = (mode == B64_MODE_STD_PADDED) ? B64_STD_ALPHA : B64_URL_ALPHA;
    const v128_t lut = (mode == B64_MODE_STD_PADDED)
        ? wasm_i8x16_const(
              71, -4, -4, -4, -4, -4, -4, -4,
              -4, -4, -4, -19, -16, 65, 0, 0)
        : wasm_i8x16_const(
              71, -4, -4, -4, -4, -4, -4, -4,
              -4, -4, -4, -17, 32, 65, 0, 0);

    const v128_t c51 = wasm_i8x16_splat(51);
    const v128_t c26 = wasm_i8x16_splat(26);
    const v128_t c_neg13 = wasm_i8x16_splat((int8_t)-13);

    const v128_t m0 = wasm_i32x4_splat(0x0FC00000);
    const v128_t m1 = wasm_i32x4_splat(0x0000FC00);
    const v128_t m2 = wasm_i32x4_splat(0x003F0000);
    const v128_t m3 = wasm_i32x4_splat(0x000003F0);

    size_t i = 0;
    size_t o = 0;

    /* Process 12 input bytes -> 16 output bytes while at least 16 readable bytes remain */
    while (i + 16 <= src_len) {
        v128_t in = wasm_v128_load(src + i);
        /* Group each 3 input bytes [b0, b1, b2] into [b1, b0, b2, b1] LE u32 */
        v128_t w = wasm_i8x16_shuffle(
            in, in,
            1, 0, 2, 1,
            4, 3, 5, 4,
            7, 6, 8, 7,
            10, 9, 11, 10
        );

        v128_t t0 = wasm_u32x4_shr(wasm_v128_and(w, m0), 6);
        v128_t t1 = wasm_u32x4_shr(wasm_v128_and(w, m1), 10);
        v128_t t2 = wasm_i32x4_shl(wasm_v128_and(w, m2), 8);
        v128_t t3 = wasm_i32x4_shl(wasm_v128_and(w, m3), 4);
        v128_t indices = wasm_v128_or(wasm_v128_or(t0, t1), wasm_v128_or(t2, t3));

        v128_t res = wasm_u8x16_sub_sat(indices, c51);
        v128_t lt26 = wasm_u8x16_lt(indices, c26);
        v128_t lut_idx = wasm_i8x16_sub(res, wasm_v128_and(lt26, c_neg13));
        v128_t ascii = wasm_i8x16_add(indices, wasm_i8x16_swizzle(lut, lut_idx));

        wasm_v128_store(dst + o, ascii);
        i += 12;
        o += 16;
    }

    while (i + 3 <= src_len) {
        uint32_t v = ((uint32_t)src[i] << 16) | ((uint32_t)src[i + 1] << 8) | (uint32_t)src[i + 2];
        dst[o]     = (uint8_t)alpha[(v >> 18) & 0x3F];
        dst[o + 1] = (uint8_t)alpha[(v >> 12) & 0x3F];
        dst[o + 2] = (uint8_t)alpha[(v >> 6) & 0x3F];
        dst[o + 3] = (uint8_t)alpha[v & 0x3F];
        i += 3;
        o += 4;
    }

    size_t rem = src_len - i;
    if (rem == 1) {
        uint32_t b0 = src[i];
        dst[o++] = (uint8_t)alpha[b0 >> 2];
        dst[o++] = (uint8_t)alpha[(b0 & 0x03) << 4];
        if (mode != B64_MODE_URL_UNPADDED) {
            dst[o++] = '=';
            dst[o++] = '=';
        }
    } else if (rem == 2) {
        uint32_t b0 = src[i];
        uint32_t b1 = src[i + 1];
        dst[o++] = (uint8_t)alpha[b0 >> 2];
        dst[o++] = (uint8_t)alpha[((b0 & 0x03) << 4) | (b1 >> 4)];
        dst[o++] = (uint8_t)alpha[(b1 & 0x0F) << 2];
        if (mode != B64_MODE_URL_UNPADDED) {
            dst[o++] = '=';
        }
    }

    return o;
}

size_t b64_decode_simd(const uint8_t *src, size_t src_len, uint8_t *dst, b64_mode_t mode) {
    if (src_len == 0) return 0;

    size_t body_len = src_len;
    size_t pad = 0;

    if (mode == B64_MODE_URL_UNPADDED) {
        if ((src_len & 3u) == 1u) return (size_t)-1;
        /* Unpadded mode strictly rejects '=' padding characters */
    } else {
        if ((src_len & 3u) != 0u) return (size_t)-1;
        if (src[src_len - 1] == '=') {
            pad = 1;
            if (src[src_len - 2] == '=') {
                pad = 2;
            }
        }
        body_len = src_len - pad;
    }

    const v128_t mask_0f = wasm_i8x16_splat(0x0F);

    /*
     * 6-bit error classification across all 256 byte values:
     *   bit 0 (0x01): hi == 0x2
     *   bit 1 (0x02): hi == 0x3
     *   bit 2 (0x04): hi == 0x4 or 0x6
     *   bit 3 (0x08): hi == 0x5
     *   bit 4 (0x10): hi == 0x7
     *   bit 5 (0x20): hi in {0, 1, 8..15}
     */
    const v128_t hi_lut = wasm_i8x16_const(
        0x20, 0x20, 0x01, 0x02, 0x04, 0x08, 0x04, 0x10,
        0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20, 0x20
    );

    const v128_t lo_lut = (mode == B64_MODE_STD_PADDED)
        ? wasm_i8x16_const(
              0x25, 0x21, 0x21, 0x21, 0x21, 0x21, 0x21, 0x21,
              0x21, 0x21, 0x23, 0x3A, 0x3B, 0x3B, 0x3B, 0x3A)
        /* Base64URL: lo=0xD allowed for hi=2 (no bit 0); lo=0xF allowed for hi=5 (no bit 3) */
        : wasm_i8x16_const(
              0x25, 0x21, 0x21, 0x21, 0x21, 0x21, 0x21, 0x21,
              0x21, 0x21, 0x23, 0x3B, 0x3B, 0x3A, 0x3B, 0x33);

    const v128_t roll_lut = (mode == B64_MODE_STD_PADDED)
        ? wasm_i8x16_const(
              0, 0, 19, 4, -65, -65, -71, -71,
              16, 0, 0, 0, 0, 0, 0, 0)
        : wasm_i8x16_const(
              0, 0, 17, 4, -65, -65, -71, -71,
              -32, 0, 0, 0, 0, 0, 0, 0);

    const v128_t special_char = wasm_i8x16_splat((mode == B64_MODE_STD_PADDED) ? '/' : '_');
    const v128_t roll_delta_mask = wasm_i8x16_splat((mode == B64_MODE_STD_PADDED) ? 6 : 3);

    const v128_t pm0 = wasm_i32x4_splat(0x0000003F);
    const v128_t pm1 = wasm_i32x4_splat(0x00003000);
    const v128_t pm2 = wasm_i32x4_splat(0x00000F00);
    const v128_t pm3 = wasm_i32x4_splat(0x003C0000);
    const v128_t pm4 = wasm_i32x4_splat(0x00030000);
    const v128_t pm5 = wasm_i32x4_splat(0x3F000000);

    size_t i = 0;
    size_t o = 0;

    /* Decode 16 valid Base64 bytes -> 12 output bytes per iteration */
    while (i + 16 <= body_len) {
        v128_t in = wasm_v128_load(src + i);
        v128_t lo_nib = wasm_v128_and(in, mask_0f);
        v128_t hi_nib = wasm_v128_and(wasm_u16x8_shr(in, 4), mask_0f);

        v128_t err = wasm_v128_and(
            wasm_i8x16_swizzle(lo_lut, lo_nib),
            wasm_i8x16_swizzle(hi_lut, hi_nib)
        );
        if (wasm_v128_any_true(err)) {
            return (size_t)-1;
        }

        v128_t is_spec = wasm_i8x16_eq(in, special_char);
        v128_t roll_idx = wasm_i8x16_add(hi_nib, wasm_v128_and(is_spec, roll_delta_mask));
        v128_t sextets = wasm_i8x16_add(in, wasm_i8x16_swizzle(roll_lut, roll_idx));

        /* Pack 4x 6-bit lanes [s0, s1, s2, s3] into [b0, b1, b2, 0] */
        v128_t b0 = wasm_v128_or(
            wasm_i32x4_shl(wasm_v128_and(sextets, pm0), 2),
            wasm_u32x4_shr(wasm_v128_and(sextets, pm1), 12)
        );
        v128_t b1 = wasm_v128_or(
            wasm_i32x4_shl(wasm_v128_and(sextets, pm2), 4),
            wasm_u32x4_shr(wasm_v128_and(sextets, pm3), 10)
        );
        v128_t b2 = wasm_v128_or(
            wasm_i32x4_shl(wasm_v128_and(sextets, pm4), 6),
            wasm_u32x4_shr(wasm_v128_and(sextets, pm5), 8)
        );
        v128_t words = wasm_v128_or(wasm_v128_or(b0, b1), b2);

        /* Compact [0,1,2, 4,5,6, 8,9,10, 12,13,14] to bytes 0..11 */
        v128_t packed = wasm_i8x16_shuffle(
            words, words,
            0, 1, 2, 4, 5, 6, 8, 9, 10, 12, 13, 14, 0, 0, 0, 0
        );
        wasm_v128_store(dst + o, packed);
        i += 16;
        o += 12;
    }

    while (i + 4 <= body_len) {
        int s0 = decode_char_scalar(src[i], mode);
        int s1 = decode_char_scalar(src[i + 1], mode);
        int s2 = decode_char_scalar(src[i + 2], mode);
        int s3 = decode_char_scalar(src[i + 3], mode);
        if ((s0 | s1 | s2 | s3) < 0) return (size_t)-1;
        dst[o]     = (uint8_t)((s0 << 2) | (s1 >> 4));
        dst[o + 1] = (uint8_t)(((s1 & 0x0F) << 4) | (s2 >> 2));
        dst[o + 2] = (uint8_t)(((s2 & 0x03) << 6) | s3);
        i += 4;
        o += 3;
    }

    size_t tail = body_len - i;
    if (tail == 1) {
        return (size_t)-1;
    } else if (tail == 2) {
        int s0 = decode_char_scalar(src[i], mode);
        int s1 = decode_char_scalar(src[i + 1], mode);
        if ((s0 | s1) < 0) return (size_t)-1;
        /* Canonical check: bottom 4 bits of s1 MUST be zero */
        if ((s1 & 0x0F) != 0) return (size_t)-1;
        dst[o++] = (uint8_t)((s0 << 2) | (s1 >> 4));
    } else if (tail == 3) {
        int s0 = decode_char_scalar(src[i], mode);
        int s1 = decode_char_scalar(src[i + 1], mode);
        int s2 = decode_char_scalar(src[i + 2], mode);
        if ((s0 | s1 | s2) < 0) return (size_t)-1;
        /* Canonical check: bottom 2 bits of s2 MUST be zero */
        if ((s2 & 0x03) != 0) return (size_t)-1;
        dst[o++] = (uint8_t)((s0 << 2) | (s1 >> 4));
        dst[o++] = (uint8_t)(((s1 & 0x0F) << 4) | (s2 >> 2));
    }

    return o;
}
