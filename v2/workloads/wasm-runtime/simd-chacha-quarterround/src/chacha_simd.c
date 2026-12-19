#include "chacha_simd.h"
#include <wasm_simd128.h>

static inline uint32_t load_le32(const uint8_t *p) {
    return ((uint32_t)p[0])
         | ((uint32_t)p[1] << 8)
         | ((uint32_t)p[2] << 16)
         | ((uint32_t)p[3] << 24);
}

static inline void store_le32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v);
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

/* Rotate each 32-bit lane left by 16 bits via i8x16.shuffle */
static inline v128_t rotl16_u32x4(v128_t x) {
    return wasm_i8x16_shuffle(x, x, 2, 3, 0, 1, 6, 7, 4, 5, 10, 11, 8, 9, 14, 15, 12, 13);
}

/* Rotate each 32-bit lane left by 8 bits via i8x16.shuffle */
static inline v128_t rotl8_u32x4(v128_t x) {
    return wasm_i8x16_shuffle(x, x, 3, 0, 1, 2, 7, 4, 5, 6, 11, 8, 9, 10, 15, 12, 13, 14);
}

static inline v128_t rotl12_u32x4(v128_t x) {
    return wasm_v128_or(wasm_i32x4_shl(x, 12), wasm_u32x4_shr(x, 20));
}

static inline v128_t rotl7_u32x4(v128_t x) {
    return wasm_v128_or(wasm_i32x4_shl(x, 7), wasm_u32x4_shr(x, 25));
}

#define QUARTERROUND_4X(a, b, c, d)          \
    do {                                     \
        (a) = wasm_i32x4_add((a), (b));      \
        (d) = wasm_v128_xor((d), (a));       \
        (d) = rotl16_u32x4((d));             \
        (c) = wasm_i32x4_add((c), (d));      \
        (b) = wasm_v128_xor((b), (c));       \
        (b) = rotl12_u32x4((b));             \
        (a) = wasm_i32x4_add((a), (b));      \
        (d) = wasm_v128_xor((d), (a));       \
        (d) = rotl8_u32x4((d));              \
        (c) = wasm_i32x4_add((c), (d));      \
        (b) = wasm_v128_xor((b), (c));       \
        (b) = rotl7_u32x4((b));              \
    } while (0)

/*
 * Transpose a 4x4 group of i32x4 vectors:
 * Input:  r0 = [b0w0, b1w0, b2w0, b3w0] ... r3 = [b0w3, b1w3, b2w3, b3w3]
 * Output: out[0] = [b0w0..b0w3] (block 0), ..., out[3] = [b3w0..b3w3] (block 3)
 */
static inline void transpose_4x4(v128_t r0, v128_t r1, v128_t r2, v128_t r3, v128_t out[4]) {
    v128_t t0 = wasm_i32x4_shuffle(r0, r1, 0, 4, 1, 5);
    v128_t t1 = wasm_i32x4_shuffle(r2, r3, 0, 4, 1, 5);
    v128_t t2 = wasm_i32x4_shuffle(r0, r1, 2, 6, 3, 7);
    v128_t t3 = wasm_i32x4_shuffle(r2, r3, 2, 6, 3, 7);

    out[0] = wasm_i32x4_shuffle(t0, t1, 0, 1, 4, 5);
    out[1] = wasm_i32x4_shuffle(t0, t1, 2, 3, 6, 7);
    out[2] = wasm_i32x4_shuffle(t2, t3, 0, 1, 4, 5);
    out[3] = wasm_i32x4_shuffle(t2, t3, 2, 3, 6, 7);
}

static void chacha20_4blocks(
    uint8_t keystream[256],
    const uint32_t state[16],
    uint32_t ctr0
) {
    v128_t init[16];
    for (int i = 0; i < 16; i++) {
        init[i] = wasm_i32x4_splat((int32_t)state[i]);
    }
    init[12] = wasm_i32x4_make(
        (int32_t)(ctr0 + 0u),
        (int32_t)(ctr0 + 1u),
        (int32_t)(ctr0 + 2u),
        (int32_t)(ctr0 + 3u)
    );

    v128_t x[16];
    for (int i = 0; i < 16; i++) {
        x[i] = init[i];
    }

    for (int round = 0; round < 10; round++) {
        /* Column rounds */
        QUARTERROUND_4X(x[0], x[4], x[ 8], x[12]);
        QUARTERROUND_4X(x[1], x[5], x[ 9], x[13]);
        QUARTERROUND_4X(x[2], x[6], x[10], x[14]);
        QUARTERROUND_4X(x[3], x[7], x[11], x[15]);
        /* Diagonal rounds */
        QUARTERROUND_4X(x[0], x[5], x[10], x[15]);
        QUARTERROUND_4X(x[1], x[6], x[11], x[12]);
        QUARTERROUND_4X(x[2], x[7], x[ 8], x[13]);
        QUARTERROUND_4X(x[3], x[4], x[ 9], x[14]);
    }

    for (int i = 0; i < 16; i++) {
        x[i] = wasm_i32x4_add(x[i], init[i]);
    }

    /* Transpose each 4-word group across the 4 blocks and store 256 bytes */
    for (int g = 0; g < 4; g++) {
        v128_t blk[4];
        transpose_4x4(x[g * 4 + 0], x[g * 4 + 1], x[g * 4 + 2], x[g * 4 + 3], blk);
        wasm_v128_store(keystream + 0 * 64 + g * 16, blk[0]);
        wasm_v128_store(keystream + 1 * 64 + g * 16, blk[1]);
        wasm_v128_store(keystream + 2 * 64 + g * 16, blk[2]);
        wasm_v128_store(keystream + 3 * 64 + g * 16, blk[3]);
    }
}

static void init_ietf_state(uint32_t state[16], const uint8_t key[32], const uint8_t nonce[12], uint32_t counter) {
    state[0]  = 0x61707865u;
    state[1]  = 0x3320646eu;
    state[2]  = 0x79622d32u;
    state[3]  = 0x6b206574u;
    for (int i = 0; i < 8; i++) {
        state[4 + i] = load_le32(key + i * 4);
    }
    state[12] = counter;
    state[13] = load_le32(nonce + 0);
    state[14] = load_le32(nonce + 4);
    state[15] = load_le32(nonce + 8);
}

void chacha20_ietf_simd4_xor(
    uint8_t *out,
    const uint8_t *in,
    size_t len,
    const uint8_t key[32],
    const uint8_t nonce[12],
    uint32_t counter
) {
    uint32_t state[16];
    init_ietf_state(state, key, nonce, counter);

    uint8_t ks[256];
    size_t offset = 0;
    uint32_t ctr = counter;

    while (offset + 256 <= len) {
        chacha20_4blocks(ks, state, ctr);
        for (size_t i = 0; i < 256; i += 16) {
            v128_t v_ks = wasm_v128_load(ks + i);
            v128_t v_in = in ? wasm_v128_load(in + offset + i) : wasm_i32x4_splat(0);
            wasm_v128_store(out + offset + i, wasm_v128_xor(v_ks, v_in));
        }
        offset += 256;
        ctr += 4;
    }

    if (offset < len) {
        chacha20_4blocks(ks, state, ctr);
        size_t rem = len - offset;
        for (size_t i = 0; i < rem; i++) {
            uint8_t p = in ? in[offset + i] : 0;
            out[offset + i] = p ^ ks[i];
        }
    }
    (void)store_le32;
}

void chacha20_poly1305_key_simd4(
    uint8_t poly_key[32],
    const uint8_t key[32],
    const uint8_t nonce[12]
) {
    uint8_t zeros[64];
    for (int i = 0; i < 64; i++) zeros[i] = 0;
    uint8_t block0[64];
    chacha20_ietf_simd4_xor(block0, zeros, 64, key, nonce, 0);
    for (int i = 0; i < 32; i++) poly_key[i] = block0[i];
}
