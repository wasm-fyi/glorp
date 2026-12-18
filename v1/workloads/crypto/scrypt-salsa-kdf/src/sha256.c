#include "sha256.h"
#include "glorp_shim.h"
#include <string.h>

static const uint32_t K256[64] = {
    0x428a2f98U, 0x71374491U, 0xb5c0fbcfU, 0xe9b5dba5U, 0x3956c25bU, 0x59f111f1U, 0x923f82a4U, 0xab1c5ed5U,
    0xd807aa98U, 0x12835b01U, 0x243185beU, 0x550c7dc3U, 0x72be5d74U, 0x80deb1feU, 0x9bdc06a7U, 0xc19bf174U,
    0xe49b69c1U, 0xefbe4786U, 0x0fc19dc6U, 0x240ca1ccU, 0x2de92c6fU, 0x4a7484aaU, 0x5cb0a9dcU, 0x76f988daU,
    0x983e5152U, 0xa831c66dU, 0xb00327c8U, 0xbf597fc7U, 0xc6e00bf3U, 0xd5a79147U, 0x06ca6351U, 0x14292967U,
    0x27b70a85U, 0x2e1b2138U, 0x4d2c6dfcU, 0x53380d13U, 0x650a7354U, 0x766a0abbU, 0x81c2c92eU, 0x92722c85U,
    0xa2bfe8a1U, 0xa81a664bU, 0xc24b8b70U, 0xc76c51a3U, 0xd192e819U, 0xd6990624U, 0xf40e3585U, 0x106aa070U,
    0x19a4c116U, 0x1e376c08U, 0x2748774cU, 0x34b0bcb5U, 0x391c0cb3U, 0x4ed8aa4aU, 0x5b9cca4fU, 0x682e6ff3U,
    0x748f82eeU, 0x78a5636fU, 0x84c87814U, 0x8cc70208U, 0x90befffaU, 0xa4506cebU, 0xbef9a3f7U, 0xc67178f2U
};

static inline uint32_t rotr32(uint32_t x, uint32_t n) {
    return (x >> n) | (x << (32U - n));
}

static inline uint32_t read_be32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static inline void write_be32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)v;
}

static void sha256_compress(uint32_t state[8], const uint8_t block[64]) {
    uint32_t W[64];
    for (size_t i = 0; i < 16; i++) {
        W[i] = read_be32(block + i * 4);
    }
    for (size_t i = 16; i < 64; i++) {
        uint32_t s0 = rotr32(W[i - 15], 7) ^ rotr32(W[i - 15], 18) ^ (W[i - 15] >> 3);
        uint32_t s1 = rotr32(W[i - 2], 17) ^ rotr32(W[i - 2], 19) ^ (W[i - 2] >> 10);
        W[i] = W[i - 16] + s0 + W[i - 7] + s1;
    }

    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint32_t e = state[4], f = state[5], g = state[6], h = state[7];

    for (size_t i = 0; i < 64; i++) {
        uint32_t S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
        uint32_t ch = (e & f) ^ ((~e) & g);
        uint32_t temp1 = h + S1 + ch + K256[i] + W[i];
        uint32_t S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
        uint32_t maj = (a & b) ^ (a & c) ^ (b & c);
        uint32_t temp2 = S0 + maj;

        h = g; g = f; f = e; e = d + temp1;
        d = c; c = b; b = a; a = temp1 + temp2;
    }

    state[0] += a; state[1] += b; state[2] += c; state[3] += d;
    state[4] += e; state[5] += f; state[6] += g; state[7] += h;
}

void sha256_init(sha256_ctx_t *ctx) {
    ctx->state[0] = 0x6a09e667U;
    ctx->state[1] = 0xbb67ae85U;
    ctx->state[2] = 0x3c6ef372U;
    ctx->state[3] = 0xa54ff53aU;
    ctx->state[4] = 0x510e527fU;
    ctx->state[5] = 0x9b05688cU;
    ctx->state[6] = 0x1f83d9abU;
    ctx->state[7] = 0x5be0cd19U;
    ctx->count = 0;
}

void sha256_update(sha256_ctx_t *ctx, const uint8_t *data, size_t len) {
    size_t idx = (size_t)(ctx->count & 63U);
    ctx->count += len;

    size_t off = 0;
    if (idx > 0 && idx + len >= 64) {
        memcpy(ctx->buf + idx, data, 64 - idx);
        sha256_compress(ctx->state, ctx->buf);
        off = 64 - idx;
        idx = 0;
    }
    while (off + 64 <= len) {
        sha256_compress(ctx->state, data + off);
        off += 64;
    }
    if (off < len) {
        memcpy(ctx->buf + idx, data + off, len - off);
    }
}

void sha256_final(sha256_ctx_t *ctx, uint8_t digest[32]) {
    size_t idx = (size_t)(ctx->count & 63U);
    uint64_t bit_len = ctx->count << 3;

    ctx->buf[idx++] = 0x80;
    if (idx > 56) {
        memset(ctx->buf + idx, 0, 64 - idx);
        sha256_compress(ctx->state, ctx->buf);
        idx = 0;
    }
    memset(ctx->buf + idx, 0, 56 - idx);
    write_be32(ctx->buf + 56, (uint32_t)(bit_len >> 32));
    write_be32(ctx->buf + 60, (uint32_t)bit_len);
    sha256_compress(ctx->state, ctx->buf);

    for (size_t i = 0; i < 8; i++) {
        write_be32(digest + i * 4, ctx->state[i]);
    }
}

typedef struct {
    sha256_ctx_t ictx;
    sha256_ctx_t octx;
} hmac_sha256_ctx_t;

static void hmac_sha256_init(hmac_sha256_ctx_t *hctx, const uint8_t *key, size_t key_len) {
    uint8_t kh[32];
    uint8_t kpad[64];
    memset(kpad, 0, 64);

    if (key_len > 64) {
        sha256_ctx_t t;
        sha256_init(&t);
        sha256_update(&t, key, key_len);
        sha256_final(&t, kh);
        memcpy(kpad, kh, 32);
    } else if (key_len > 0) {
        memcpy(kpad, key, key_len);
    }

    uint8_t ipad[64], opad[64];
    for (size_t i = 0; i < 64; i++) {
        ipad[i] = kpad[i] ^ 0x36U;
        opad[i] = kpad[i] ^ 0x5cU;
    }

    sha256_init(&hctx->ictx);
    sha256_update(&hctx->ictx, ipad, 64);

    sha256_init(&hctx->octx);
    sha256_update(&hctx->octx, opad, 64);
}

void hmac_sha256(const uint8_t *key, size_t key_len,
                 const uint8_t *msg, size_t msg_len,
                 uint8_t out[32]) {
    hmac_sha256_ctx_t hctx;
    hmac_sha256_init(&hctx, key, key_len);
    sha256_update(&hctx.ictx, msg, msg_len);

    uint8_t inner[32];
    sha256_final(&hctx.ictx, inner);

    sha256_update(&hctx.octx, inner, 32);
    sha256_final(&hctx.octx, out);
}

void pbkdf2_hmac_sha256(const uint8_t *password, size_t pass_len,
                        const uint8_t *salt, size_t salt_len,
                        uint32_t iterations,
                        uint8_t *dk, size_t dk_len) {
    hmac_sha256_ctx_t base;
    hmac_sha256_init(&base, password, pass_len);

    uint32_t block_idx = 1;
    size_t off = 0;

    while (off < dk_len) {
        uint8_t be_idx[4];
        write_be32(be_idx, block_idx);

        sha256_ctx_t ictx = base.ictx;
        sha256_ctx_t octx = base.octx;
        uint8_t U[32], T[32];

        if (salt_len > 0) {
            sha256_update(&ictx, salt, salt_len);
        }
        sha256_update(&ictx, be_idx, 4);
        sha256_final(&ictx, U);

        sha256_update(&octx, U, 32);
        sha256_final(&octx, U);
        memcpy(T, U, 32);

        for (uint32_t it = 1; it < iterations; it++) {
            ictx = base.ictx;
            octx = base.octx;
            sha256_update(&ictx, U, 32);
            sha256_final(&ictx, U);
            sha256_update(&octx, U, 32);
            sha256_final(&octx, U);
            for (size_t k = 0; k < 32; k++) {
                T[k] ^= U[k];
            }
        }

        size_t take = dk_len - off;
        if (take > 32) take = 32;
        memcpy(dk + off, T, take);
        off += take;
        block_idx++;
    }
}
