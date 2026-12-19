#include "aes_gcm.h"
#include "aes.h"
#include <string.h>

static void gf128_mul(uint8_t x[16], const uint8_t y[16]) {
    uint8_t z[16];
    uint8_t v[16];
    memset(z, 0, 16);
    memcpy(v, y, 16);

    for (int i = 0; i < 16; i++) {
        for (int bit = 7; bit >= 0; bit--) {
            uint8_t mask = (uint8_t)(0u - ((x[i] >> bit) & 1u));
            for (int k = 0; k < 16; k++) {
                z[k] ^= v[k] & mask;
            }
            uint8_t lsb = v[15] & 1u;
            for (int k = 15; k > 0; k--) {
                v[k] = (uint8_t)((v[k] >> 1) | (v[k - 1] << 7));
            }
            v[0] >>= 1;
            v[0] ^= (uint8_t)(0xe1u & (0u - lsb));
        }
    }
    memcpy(x, z, 16);
}

static void ghash_update(uint8_t y[16], const uint8_t h[16], const uint8_t *data, size_t len) {
    size_t off = 0;
    while (off < len) {
        uint8_t blk[16];
        memset(blk, 0, 16);
        size_t take = (len - off < 16) ? (len - off) : 16;
        memcpy(blk, data + off, take);
        for (int i = 0; i < 16; i++) y[i] ^= blk[i];
        gf128_mul(y, h);
        off += take;
    }
}

static void gcm_gctr(const struct AES_ctx *ctx, const uint8_t icb[16], const uint8_t *in, size_t len, uint8_t *out) {
    uint8_t cb[16];
    memcpy(cb, icb, 16);
    size_t off = 0;
    while (off < len) {
        uint8_t ks[16];
        memcpy(ks, cb, 16);
        AES_ECB_encrypt(ctx, ks);
        size_t take = (len - off < 16) ? (len - off) : 16;
        for (size_t i = 0; i < take; i++) {
            out[off + i] = in[off + i] ^ ks[i];
        }
        for (int k = 15; k >= 12; k--) {
            if (++cb[k] != 0) break;
        }
        off += take;
    }
}

static void gcm_compute_tag(
    const struct AES_ctx *ctx,
    const uint8_t h[16],
    const uint8_t j0[16],
    const uint8_t *aad, size_t aad_len,
    const uint8_t *ct, size_t ct_len,
    uint8_t tag[16]
) {
    uint8_t y[16];
    memset(y, 0, 16);
    ghash_update(y, h, aad, aad_len);
    ghash_update(y, h, ct, ct_len);

    uint8_t lens[16];
    uint64_t aad_bits = (uint64_t)aad_len * 8ULL;
    uint64_t ct_bits = (uint64_t)ct_len * 8ULL;
    for (int i = 0; i < 8; i++) {
        lens[i] = (uint8_t)(aad_bits >> (56 - 8 * i));
        lens[8 + i] = (uint8_t)(ct_bits >> (56 - 8 * i));
    }
    ghash_update(y, h, lens, 16);

    uint8_t ej0[16];
    memcpy(ej0, j0, 16);
    AES_ECB_encrypt(ctx, ej0);
    for (int i = 0; i < 16; i++) {
        tag[i] = y[i] ^ ej0[i];
    }
}

void aes128_gcm_seal(
    const uint8_t key[16],
    const uint8_t iv[12],
    const uint8_t *aad, size_t aad_len,
    const uint8_t *pt, size_t pt_len,
    uint8_t *ct,
    uint8_t tag[16]
) {
    struct AES_ctx ctx;
    AES_init_ctx(&ctx, key);

    uint8_t h[16];
    memset(h, 0, 16);
    AES_ECB_encrypt(&ctx, h);

    uint8_t j0[16];
    memcpy(j0, iv, 12);
    j0[12] = 0; j0[13] = 0; j0[14] = 0; j0[15] = 1;

    uint8_t icb[16];
    memcpy(icb, j0, 16);
    icb[15] = 2;

    gcm_gctr(&ctx, icb, pt, pt_len, ct);
    gcm_compute_tag(&ctx, h, j0, aad, aad_len, ct, pt_len, tag);
}

bool aes128_gcm_open(
    const uint8_t key[16],
    const uint8_t iv[12],
    const uint8_t *aad, size_t aad_len,
    const uint8_t *ct, size_t ct_len,
    const uint8_t tag[16],
    uint8_t *pt
) {
    struct AES_ctx ctx;
    AES_init_ctx(&ctx, key);

    uint8_t h[16];
    memset(h, 0, 16);
    AES_ECB_encrypt(&ctx, h);

    uint8_t j0[16];
    memcpy(j0, iv, 12);
    j0[12] = 0; j0[13] = 0; j0[14] = 0; j0[15] = 1;

    uint8_t expected_tag[16];
    gcm_compute_tag(&ctx, h, j0, aad, aad_len, ct, ct_len, expected_tag);

    uint8_t diff = 0;
    for (int i = 0; i < 16; i++) {
        diff |= expected_tag[i] ^ tag[i];
    }
    if (diff != 0) {
        memset(pt, 0, ct_len);
        return false;
    }

    uint8_t icb[16];
    memcpy(icb, j0, 16);
    icb[15] = 2;
    gcm_gctr(&ctx, icb, ct, ct_len, pt);
    return true;
}
