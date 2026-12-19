#include "tacacs.h"

/* RFC 1321 MD5 for RFC 8907 Section 4.5 TACACS+ body obfuscation pseudo-pad */

typedef struct {
    uint32_t state[4];
    uint64_t count;
    uint8_t  buf[64];
} Md5Ctx;

static inline uint32_t rotl32(uint32_t x, uint32_t n) {
    return (x << n) | (x >> (32u - n));
}

static const uint32_t MD5_K[64] = {
    0xd76aa478u, 0xe8c7b756u, 0x242070dbu, 0xc1bdceeeu,
    0xf57c0fafu, 0x4787c62au, 0xa8304613u, 0xfd469501u,
    0x698098d8u, 0x8b44f7afu, 0xffff5bb1u, 0x895cd7beu,
    0x6b901122u, 0xfd987193u, 0xa679438eu, 0x49b40821u,
    0xf61e2562u, 0xc040b340u, 0x265e5a51u, 0xe9b6c7aau,
    0xd62f105du, 0x02441453u, 0xd8a1e681u, 0xe7d3fbc8u,
    0x21e1cde6u, 0xc33707d6u, 0xf4d50d87u, 0x455a14edu,
    0xa9e3e905u, 0xfcefa3f8u, 0x676f02d9u, 0x8d2a4c8au,
    0xfffa3942u, 0x8771f681u, 0x6d9d6122u, 0xfde5380cu,
    0xa4beea44u, 0x4bdecfa9u, 0xf6bb4b60u, 0xbebfbc70u,
    0x289b7ec6u, 0xeaa127fau, 0xd4ef3085u, 0x04881d05u,
    0xd9d4d039u, 0xe6db99e5u, 0x1fa27cf8u, 0xc4ac5665u,
    0xf4292244u, 0x432aff97u, 0xab9423a7u, 0xfc93a039u,
    0x655b59c3u, 0x8f0ccc92u, 0xffeff47du, 0x85845dd1u,
    0x6fa87e4fu, 0xfe2ce6e0u, 0xa3014314u, 0x4e0811a1u,
    0xf7537e82u, 0xbd3af235u, 0x2ad7d2bbu, 0xeb86d391u
};

static const uint8_t MD5_R[64] = {
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20, 5,  9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
};

static void md5_block(Md5Ctx *ctx, const uint8_t blk[64]) {
    uint32_t m[16];
    for (uint32_t i = 0; i < 16; i++) {
        m[i] = (uint32_t)blk[i * 4] |
               ((uint32_t)blk[i * 4 + 1] << 8) |
               ((uint32_t)blk[i * 4 + 2] << 16) |
               ((uint32_t)blk[i * 4 + 3] << 24);
    }
    uint32_t a = ctx->state[0], b = ctx->state[1], c = ctx->state[2], d = ctx->state[3];
    for (uint32_t i = 0; i < 64; i++) {
        uint32_t f, g;
        if (i < 16) {
            f = (b & c) | ((~b) & d);
            g = i;
        } else if (i < 32) {
            f = (d & b) | ((~d) & c);
            g = (5u * i + 1u) & 15u;
        } else if (i < 48) {
            f = b ^ c ^ d;
            g = (3u * i + 5u) & 15u;
        } else {
            f = c ^ (b | (~d));
            g = (7u * i) & 15u;
        }
        uint32_t tmp = d;
        d = c;
        c = b;
        b = b + rotl32(a + f + MD5_K[i] + m[g], MD5_R[i]);
        a = tmp;
    }
    ctx->state[0] += a;
    ctx->state[1] += b;
    ctx->state[2] += c;
    ctx->state[3] += d;
}

static void md5_init(Md5Ctx *ctx) {
    ctx->state[0] = 0x67452301u;
    ctx->state[1] = 0xefcdab89u;
    ctx->state[2] = 0x98badcfeu;
    ctx->state[3] = 0x10325476u;
    ctx->count = 0;
}

static void md5_update(Md5Ctx *ctx, const uint8_t *data, uint32_t len) {
    uint32_t idx = (uint32_t)(ctx->count & 63u);
    ctx->count += len;
    uint32_t i = 0;
    if (idx > 0 && idx + len >= 64u) {
        memcpy(ctx->buf + idx, data, 64u - idx);
        md5_block(ctx, ctx->buf);
        i = 64u - idx;
        idx = 0;
    }
    while (i + 64u <= len) {
        md5_block(ctx, data + i);
        i += 64u;
    }
    if (i < len) {
        memcpy(ctx->buf + idx, data + i, len - i);
    }
}

static void md5_final(Md5Ctx *ctx, uint8_t out[16]) {
    uint64_t bit_len = ctx->count * 8u;
    uint32_t idx = (uint32_t)(ctx->count & 63u);
    ctx->buf[idx++] = 0x80u;
    if (idx > 56u) {
        while (idx < 64u) ctx->buf[idx++] = 0;
        md5_block(ctx, ctx->buf);
        idx = 0;
    }
    while (idx < 56u) ctx->buf[idx++] = 0;
    for (uint32_t i = 0; i < 8; i++) {
        ctx->buf[56u + i] = (uint8_t)(bit_len >> (i * 8u));
    }
    md5_block(ctx, ctx->buf);
    for (uint32_t i = 0; i < 4; i++) {
        out[i * 4 + 0] = (uint8_t)(ctx->state[i]);
        out[i * 4 + 1] = (uint8_t)(ctx->state[i] >> 8);
        out[i * 4 + 2] = (uint8_t)(ctx->state[i] >> 16);
        out[i * 4 + 3] = (uint8_t)(ctx->state[i] >> 24);
    }
}

void tacacs_obfuscate(uint32_t session_id, const uint8_t *key, uint32_t key_len,
                      uint8_t version, uint8_t seq_no,
                      uint8_t *body, uint32_t body_len) {
    uint8_t sid_be[4] = {
        (uint8_t)(session_id >> 24),
        (uint8_t)(session_id >> 16),
        (uint8_t)(session_id >> 8),
        (uint8_t)(session_id)
    };
    uint8_t prev_pad[16];
    uint32_t off = 0;
    uint32_t blk = 0;

    while (off < body_len) {
        Md5Ctx ctx;
        md5_init(&ctx);
        md5_update(&ctx, sid_be, 4);
        md5_update(&ctx, key, key_len);
        md5_update(&ctx, &version, 1);
        md5_update(&ctx, &seq_no, 1);
        if (blk > 0) {
            md5_update(&ctx, prev_pad, 16);
        }
        md5_final(&ctx, prev_pad);

        uint32_t take = body_len - off;
        if (take > 16u) take = 16u;
        for (uint32_t i = 0; i < take; i++) {
            body[off + i] ^= prev_pad[i];
        }
        off += take;
        blk++;
    }
}
