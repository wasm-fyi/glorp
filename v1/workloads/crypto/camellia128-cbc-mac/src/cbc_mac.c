#include "camellia.h"

static inline void xor_block(uint8_t dst[16], const uint8_t a[16], const uint8_t b[16]) {
    for (size_t i = 0; i < 16; i++) {
        dst[i] = (uint8_t)(a[i] ^ b[i]);
    }
}

void camellia128_cbc_encrypt(const Camellia128Ctx *ctx, const uint8_t iv[16],
                             const uint8_t *in, uint8_t *out, size_t len) {
    uint8_t prev[16];
    uint8_t xored[16];
    for (size_t i = 0; i < 16; i++) prev[i] = iv[i];

    for (size_t off = 0; off + 16 <= len; off += 16) {
        xor_block(xored, in + off, prev);
        camellia128_encrypt_block(ctx, xored, out + off);
        for (size_t i = 0; i < 16; i++) prev[i] = out[off + i];
    }
}

void camellia128_cbc_decrypt(const Camellia128Ctx *ctx, const uint8_t iv[16],
                             const uint8_t *in, uint8_t *out, size_t len) {
    uint8_t prev[16];
    uint8_t dec[16];
    for (size_t i = 0; i < 16; i++) prev[i] = iv[i];

    for (size_t off = 0; off + 16 <= len; off += 16) {
        camellia128_decrypt_block(ctx, in + off, dec);
        xor_block(out + off, dec, prev);
        for (size_t i = 0; i < 16; i++) prev[i] = in[off + i];
    }
}

void camellia128_cbc_mac_iso9797_m2(const Camellia128Ctx *ctx,
                                    const uint8_t *msg, size_t len,
                                    uint8_t tag[16]) {
    uint8_t state[16];
    uint8_t block[16];
    for (size_t i = 0; i < 16; i++) state[i] = 0;

    size_t full_blocks = len / 16u;
    size_t rem = len % 16u;

    for (size_t b = 0; b < full_blocks; b++) {
        xor_block(block, state, msg + b * 16u);
        camellia128_encrypt_block(ctx, block, state);
    }

    /* ISO/IEC 9797-1 Padding Method 2: append 0x80 then 0x00 to block boundary */
    for (size_t i = 0; i < 16; i++) block[i] = 0;
    for (size_t i = 0; i < rem; i++) block[i] = msg[full_blocks * 16u + i];
    block[rem] = 0x80u;

    xor_block(block, state, block);
    camellia128_encrypt_block(ctx, block, tag);
}

void camellia128_cbc_mac_emac(const Camellia128Ctx *k1_ctx,
                              const Camellia128Ctx *k2_ctx,
                              const uint8_t *msg, size_t len,
                              uint8_t tag[16]) {
    uint8_t intermediate[16];
    camellia128_cbc_mac_iso9797_m2(k1_ctx, msg, len, intermediate);
    camellia128_encrypt_block(k2_ctx, intermediate, tag);
}
