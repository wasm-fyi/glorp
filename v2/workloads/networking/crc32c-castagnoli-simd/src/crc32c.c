#include "crc32c.h"
#include <wasm_simd128.h>

// Reflected CRC32C (Castagnoli) polynomial: 0x82F63B78
#define CRC32C_POLY_REF 0x82F63B78u

// Precomputed 256-entry scalar table for tail reduction & cross-validation
static uint32_t g_crc_tbl[256];

// 128-bit polynomial folding nibble LUTs for a 32-bit reflected folding constant.
// Each 4-bit nibble n in [0..15] produces a 36-bit (5-byte) carryless product,
// split across 5 byte-lane v128_t tables for low and high nibbles.
typedef struct {
    v128_t lo[5];
    v128_t hi[5];
} FoldNibbleLut;

static FoldNibbleLut g_fold512_k1; // x^(512+64) mod P in reflected domain
static FoldNibbleLut g_fold512_k2; // x^512 mod P in reflected domain
static FoldNibbleLut g_fold128_k3; // x^(128+64) mod P
static FoldNibbleLut g_fold128_k4; // x^128 mod P
static FoldNibbleLut g_fold64_k5;  // x^64 mod P (128->64 reduction)

static uint32_t crc32c_raw(uint32_t c, const uint8_t *data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        c = (c >> 8) ^ g_crc_tbl[(c ^ data[i]) & 0xFFu];
    }
    return c;
}

static uint64_t clmul_u64_const(uint64_t a, uint64_t b) {
    uint64_t lo = 0;
    for (int i = 0; i < 64; i++) {
        if ((b >> i) & 1ULL) {
            lo ^= (a << i);
        }
    }
    return lo;
}

static void build_nibble_lut(FoldNibbleLut *lut, uint64_t k32) {
    uint8_t lo_bytes[5][16];
    uint8_t hi_bytes[5][16];
    for (int n = 0; n < 16; n++) {
        uint64_t p_lo = clmul_u64_const((uint64_t)n, k32);
        uint64_t p_hi = clmul_u64_const((uint64_t)(n << 4), k32);
        for (int b = 0; b < 5; b++) {
            lo_bytes[b][n] = (uint8_t)((p_lo >> (b * 8)) & 0xFFu);
            hi_bytes[b][n] = (uint8_t)((p_hi >> (b * 8)) & 0xFFu);
        }
    }
    for (int b = 0; b < 5; b++) {
        lut->lo[b] = wasm_v128_load(lo_bytes[b]);
        lut->hi[b] = wasm_v128_load(hi_bytes[b]);
    }
}

// Compute 128-bit GF(2) product of a 64-bit word (in low 64 bits of v_lo64)
// by a 32-bit folding constant whose nibble LUT is `lut`.
static inline v128_t clmul64_lut_simd(v128_t v_lo64, const FoldNibbleLut *lut) {
    const v128_t mask_0f = wasm_i8x16_splat(0x0F);
    const v128_t zero = wasm_i8x16_splat(0);

    v128_t v = wasm_i64x2_shuffle(v_lo64, zero, 0, 2);
    v128_t n_lo = wasm_v128_and(v, mask_0f);
    v128_t n_hi = wasm_v128_and(wasm_u16x8_shr(v, 4), mask_0f);

    v128_t c0 = wasm_v128_xor(wasm_i8x16_swizzle(lut->lo[0], n_lo),
                              wasm_i8x16_swizzle(lut->hi[0], n_hi));
    v128_t c1 = wasm_v128_xor(wasm_i8x16_swizzle(lut->lo[1], n_lo),
                              wasm_i8x16_swizzle(lut->hi[1], n_hi));
    v128_t c2 = wasm_v128_xor(wasm_i8x16_swizzle(lut->lo[2], n_lo),
                              wasm_i8x16_swizzle(lut->hi[2], n_hi));
    v128_t c3 = wasm_v128_xor(wasm_i8x16_swizzle(lut->lo[3], n_lo),
                              wasm_i8x16_swizzle(lut->hi[3], n_hi));
    v128_t c4 = wasm_v128_xor(wasm_i8x16_swizzle(lut->lo[4], n_lo),
                              wasm_i8x16_swizzle(lut->hi[4], n_hi));

    v128_t s1 = wasm_i8x16_shuffle(zero, c1, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30);
    v128_t s2 = wasm_i8x16_shuffle(zero, c2, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29);
    v128_t s3 = wasm_i8x16_shuffle(zero, c3, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28);
    v128_t s4 = wasm_i8x16_shuffle(zero, c4, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27);

    v128_t acc = wasm_v128_xor(c0, s1);
    acc = wasm_v128_xor(acc, s2);
    acc = wasm_v128_xor(acc, s3);
    return wasm_v128_xor(acc, s4);
}

static inline v128_t fold_128(v128_t x, const FoldNibbleLut *k_lo_lut, const FoldNibbleLut *k_hi_lut) {
    v128_t x_hi_in_lo = wasm_i64x2_shuffle(x, x, 1, 1);
    v128_t p_lo = clmul64_lut_simd(x, k_lo_lut);
    v128_t p_hi = clmul64_lut_simd(x_hi_in_lo, k_hi_lut);
    return wasm_v128_xor(p_lo, p_hi);
}

void crc32c_simd_init(void) {
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t c = i;
        for (int b = 0; b < 8; b++) {
            c = (c >> 1) ^ ((c & 1u) ? CRC32C_POLY_REF : 0u);
        }
        g_crc_tbl[i] = c;
    }

    uint8_t zbuf[64];
    for (int i = 0; i < 64; i++) zbuf[i] = 0;
    zbuf[0] = 0x01;

    uint64_t k_64b = crc32c_raw(0, zbuf, 64);
    uint64_t k_56b = crc32c_raw(0, zbuf, 56);
    uint64_t k_16b = crc32c_raw(0, zbuf, 16);
    uint64_t k_8b  = crc32c_raw(0, zbuf, 8);

    build_nibble_lut(&g_fold512_k1, k_64b);
    build_nibble_lut(&g_fold512_k2, k_56b);
    build_nibble_lut(&g_fold128_k3, k_16b);
    build_nibble_lut(&g_fold128_k4, k_8b);
    build_nibble_lut(&g_fold64_k5, k_8b);
}

uint32_t crc32c_scalar(uint32_t crc, const uint8_t *data, size_t len) {
    return crc32c_raw(crc ^ 0xFFFFFFFFu, data, len) ^ 0xFFFFFFFFu;
}

uint32_t crc32c_simd(uint32_t crc, const uint8_t *data, size_t len) {
    uint32_t c = crc ^ 0xFFFFFFFFu;

    if (len < 64) {
        return crc32c_raw(c, data, len) ^ 0xFFFFFFFFu;
    }

    v128_t x0 = wasm_v128_load(data + 0);
    v128_t x1 = wasm_v128_load(data + 16);
    v128_t x2 = wasm_v128_load(data + 32);
    v128_t x3 = wasm_v128_load(data + 48);

    v128_t crc_init = wasm_i32x4_make((int32_t)c, 0, 0, 0);
    x0 = wasm_v128_xor(x0, crc_init);

    data += 64;
    len -= 64;

    while (len >= 64) {
        v128_t y0 = wasm_v128_load(data + 0);
        v128_t y1 = wasm_v128_load(data + 16);
        v128_t y2 = wasm_v128_load(data + 32);
        v128_t y3 = wasm_v128_load(data + 48);

        x0 = wasm_v128_xor(y0, fold_128(x0, &g_fold512_k1, &g_fold512_k2));
        x1 = wasm_v128_xor(y1, fold_128(x1, &g_fold512_k1, &g_fold512_k2));
        x2 = wasm_v128_xor(y2, fold_128(x2, &g_fold512_k1, &g_fold512_k2));
        x3 = wasm_v128_xor(y3, fold_128(x3, &g_fold512_k1, &g_fold512_k2));

        data += 64;
        len -= 64;
    }

    x1 = wasm_v128_xor(x1, fold_128(x0, &g_fold128_k3, &g_fold128_k4));
    x2 = wasm_v128_xor(x2, fold_128(x1, &g_fold128_k3, &g_fold128_k4));
    x3 = wasm_v128_xor(x3, fold_128(x2, &g_fold128_k3, &g_fold128_k4));

    while (len >= 16) {
        v128_t y = wasm_v128_load(data);
        x3 = wasm_v128_xor(y, fold_128(x3, &g_fold128_k3, &g_fold128_k4));
        data += 16;
        len -= 16;
    }

    v128_t folded_lo = clmul64_lut_simd(x3, &g_fold64_k5);
    uint64_t hi64 = (uint64_t)wasm_i64x2_extract_lane(x3, 1);
    uint64_t f_lo = (uint64_t)wasm_i64x2_extract_lane(folded_lo, 0);
    uint64_t f_hi = (uint64_t)wasm_i64x2_extract_lane(folded_lo, 1);

    uint64_t r64 = hi64 ^ f_lo;
    uint32_t c64 = 0;
    for (int i = 0; i < 8; i++) {
        uint8_t b = (uint8_t)((r64 >> (i * 8)) & 0xFFu);
        c64 = (c64 >> 8) ^ g_crc_tbl[(c64 ^ b) & 0xFFu];
    }
    c = c64 ^ (uint32_t)f_hi;

    c = crc32c_raw(c, data, len);
    return c ^ 0xFFFFFFFFu;
}
