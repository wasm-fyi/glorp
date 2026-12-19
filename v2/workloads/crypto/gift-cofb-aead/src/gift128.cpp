#include "gift128.hpp"

static const uint8_t GIFT_RC[40] = {
    0x01, 0x03, 0x07, 0x0F, 0x1F, 0x3E, 0x3D, 0x3B,
    0x37, 0x2F, 0x1E, 0x3C, 0x39, 0x33, 0x27, 0x0E,
    0x1D, 0x3A, 0x35, 0x2B, 0x16, 0x2C, 0x18, 0x30,
    0x21, 0x02, 0x05, 0x0B, 0x17, 0x2E, 0x1C, 0x38,
    0x31, 0x23, 0x06, 0x0D, 0x1B, 0x36, 0x2D, 0x1A
};

static inline uint32_t load_be32(const uint8_t* p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static inline void store_be32(uint8_t* p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

// 32-bit delta-swap across all 4 lanes of v128_t simultaneously
static inline v128_t simd_swapmove(v128_t x, uint32_t mask, int shift) {
    v128_t m = wasm_u32x4_splat(mask);
    v128_t t = wasm_v128_and(wasm_v128_xor(wasm_u32x4_shr(x, shift), x), m);
    return wasm_v128_xor(wasm_v128_xor(x, t), wasm_i32x4_shl(t, shift));
}

// Byte permutation indices after 3-step 4-bit-to-byte gather for GIFT-128 PermBits:
// Row 0: (0,3,2,1), Row 1: (1,0,3,2), Row 2: (2,1,0,3), Row 3: (3,2,1,0)
static const v128_t PERM_BYTES_IDX = wasm_i8x16_const(
    0, 3, 1, 2,
    6, 4, 7, 5,
    9, 10, 8, 11,
    15, 13, 14, 12
);

// Inverse byte permutation indices for decryption InvPermBits
// InvPermBits reverses PermBits byte mapping:
// Row 0: (0,3,2,1) -> src bytes [0,2,3,1]; Row 1: [1,0,3,2]->[1,2,0,3]; etc.
static inline v128_t gift128_permbits_simd(v128_t s) {
    s = simd_swapmove(s, 0x0a0a0a0au, 3);
    s = simd_swapmove(s, 0x00cc00ccu, 6);
    s = simd_swapmove(s, 0x0000f0f0u, 12);
    return wasm_i8x16_swizzle(s, PERM_BYTES_IDX);
}

static inline uint32_t rowperm_inv_scalar(uint32_t s, int b0, int b1, int b2, int b3) {
    uint32_t t = 0;
    for (int b = 0; b < 8; b++) {
        t |= ((s >> (b + 8 * b0)) & 1u) << (4 * b + 0);
        t |= ((s >> (b + 8 * b1)) & 1u) << (4 * b + 1);
        t |= ((s >> (b + 8 * b2)) & 1u) << (4 * b + 2);
        t |= ((s >> (b + 8 * b3)) & 1u) << (4 * b + 3);
    }
    return t;
}

static inline v128_t gift128_inv_permbits_simd(v128_t s) {
    // Inverse byte swizzle + inverse bit scatter
    uint32_t s0 = rowperm_inv_scalar(wasm_u32x4_extract_lane(s, 0), 0, 3, 2, 1);
    uint32_t s1 = rowperm_inv_scalar(wasm_u32x4_extract_lane(s, 1), 1, 0, 3, 2);
    uint32_t s2 = rowperm_inv_scalar(wasm_u32x4_extract_lane(s, 2), 2, 1, 0, 3);
    uint32_t s3 = rowperm_inv_scalar(wasm_u32x4_extract_lane(s, 3), 3, 2, 1, 0);
    return wasm_u32x4_make(s0, s1, s2, s3);
}

void gift128_init_key(Gift128Key* ks, const uint8_t key[16]) {
    uint32_t w0 = load_be32(key + 0);
    uint32_t w1 = load_be32(key + 4);
    uint32_t w2 = load_be32(key + 8);
    uint32_t w3 = load_be32(key + 12);

    for (int r = 0; r < 40; r++) {
        ks->rk_u[r] = w1;
        ks->rk_v[r] = w3;
        uint32_t rc = GIFT_RC[r];
        ks->rk_c[r] = 0x80000000u ^
                      ((rc & 0x20u) << 18) ^
                      ((rc & 0x10u) << 15) ^
                      ((rc & 0x08u) << 12) ^
                      ((rc & 0x04u) << 9)  ^
                      ((rc & 0x02u) << 6)  ^
                      ((rc & 0x01u) << 3);

        uint32_t t6 = ((w3 & 0xfffc0000u) >> 2) | ((w3 & 0x00030000u) << 14);
        uint32_t t7 = ((w3 & 0x0000fff0u) >> 12) | ((w3 & 0x0000000fu) << 4);
        uint32_t nw0 = t6 | t7;
        w3 = w2;
        w2 = w1;
        w1 = w0;
        w0 = nw0;
    }
}

void gift128_encrypt_block(const Gift128Key* ks, const uint8_t in[16], uint8_t out[16]) {
    uint32_t s0 = load_be32(in + 0);
    uint32_t s1 = load_be32(in + 4);
    uint32_t s2 = load_be32(in + 8);
    uint32_t s3 = load_be32(in + 12);

    for (int r = 0; r < 40; r++) {
        // SubCells (bitsliced GIFT S-box)
        s1 ^= s0 & s2;
        s0 ^= s1 & s3;
        s2 ^= s0 | s1;
        s3 ^= s2;
        s1 ^= s3;
        s3 ^= 0xffffffffu;
        s2 ^= s0 & s1;
        uint32_t tmp = s0;
        s0 = s3;
        s3 = tmp;

        // PermBits via SIMD128 3-step gather + i8x16.swizzle across all 4 rows
        v128_t vec = wasm_u32x4_make(s0, s1, s2, s3);
        vec = gift128_permbits_simd(vec);

        // AddRoundKey + RoundConstant in SIMD128
        v128_t rk = wasm_u32x4_make(0u, ks->rk_v[r], ks->rk_u[r], ks->rk_c[r]);
        vec = wasm_v128_xor(vec, rk);

        s0 = wasm_u32x4_extract_lane(vec, 0);
        s1 = wasm_u32x4_extract_lane(vec, 1);
        s2 = wasm_u32x4_extract_lane(vec, 2);
        s3 = wasm_u32x4_extract_lane(vec, 3);
    }

    store_be32(out + 0, s0);
    store_be32(out + 4, s1);
    store_be32(out + 8, s2);
    store_be32(out + 12, s3);
}

void gift128_decrypt_block(const Gift128Key* ks, const uint8_t in[16], uint8_t out[16]) {
    uint32_t s0 = load_be32(in + 0);
    uint32_t s1 = load_be32(in + 4);
    uint32_t s2 = load_be32(in + 8);
    uint32_t s3 = load_be32(in + 12);

    for (int r = 39; r >= 0; r--) {
        // InvAddRoundKey
        v128_t rk = wasm_u32x4_make(0u, ks->rk_v[r], ks->rk_u[r], ks->rk_c[r]);
        v128_t vec = wasm_v128_xor(wasm_u32x4_make(s0, s1, s2, s3), rk);

        // InvPermBits
        vec = gift128_inv_permbits_simd(vec);
        s0 = wasm_u32x4_extract_lane(vec, 0);
        s1 = wasm_u32x4_extract_lane(vec, 1);
        s2 = wasm_u32x4_extract_lane(vec, 2);
        s3 = wasm_u32x4_extract_lane(vec, 3);

        // InvSubCells
        uint32_t tmp = s0;
        s0 = s3;
        s3 = tmp;
        s2 ^= s0 & s1;
        s3 ^= 0xffffffffu;
        s1 ^= s3;
        s3 ^= s2;
        s2 ^= s0 | s1;
        s0 ^= s1 & s3;
        s1 ^= s0 & s2;
    }

    store_be32(out + 0, s0);
    store_be32(out + 4, s1);
    store_be32(out + 8, s2);
    store_be32(out + 12, s3);
}
