#include "shake256.h"

static const uint64_t KECCAK_RC[24] = {
    0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL, 0x8000000080008000ULL,
    0x000000000000808bULL, 0x0000000080000001ULL, 0x8000000080008081ULL, 0x8000000000008009ULL,
    0x000000000000008aULL, 0x0000000000000088ULL, 0x0000000080008009ULL, 0x000000008000000aULL,
    0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL, 0x8000000000008003ULL,
    0x8000000000008002ULL, 0x8000000000000080ULL, 0x000000000000800aULL, 0x800000008000000aULL,
    0x8000000080008081ULL, 0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL
};

static const int KECCAK_RHO[24] = {
     1,  3,  6, 10, 15, 21, 28, 36, 45, 55,  2, 14,
    27, 41, 56,  8, 25, 43, 62, 18, 39, 61, 20, 44
};

static const int KECCAK_PILN[24] = {
    10,  7, 11, 17, 18,  3,  5, 16,  8, 21, 24,  4,
    15, 23, 19, 13, 12,  2, 20, 14, 22,  9,  6,  1
};

static inline uint64_t rotl64(uint64_t x, int n) {
    return (x << n) | (x >> (64 - n));
}

static void keccak_f1600(uint64_t st[25]) {
    uint64_t bc[5];
    for (int round = 0; round < 24; round++) {
        for (int i = 0; i < 5; i++) {
            bc[i] = st[i] ^ st[i + 5] ^ st[i + 10] ^ st[i + 15] ^ st[i + 20];
        }
        for (int i = 0; i < 5; i++) {
            uint64_t t = bc[(i + 4) % 5] ^ rotl64(bc[(i + 1) % 5], 1);
            for (int j = 0; j < 25; j += 5) st[j + i] ^= t;
        }
        uint64_t t = st[1];
        for (int i = 0; i < 24; i++) {
            int j = KECCAK_PILN[i];
            bc[0] = st[j];
            st[j] = rotl64(t, KECCAK_RHO[i]);
            t = bc[0];
        }
        for (int j = 0; j < 25; j += 5) {
            for (int i = 0; i < 5; i++) bc[i] = st[j + i];
            for (int i = 0; i < 5; i++) {
                st[j + i] ^= (~bc[(i + 1) % 5]) & bc[(i + 2) % 5];
            }
        }
        st[0] ^= KECCAK_RC[round];
    }
}

static void absorb_block(uint64_t st[25], const uint8_t block[136]) {
    for (int i = 0; i < 17; i++) {
        uint64_t w = 0;
        __builtin_memcpy(&w, block + i * 8, 8);
        st[i] ^= w;
    }
    keccak_f1600(st);
}

void shake256_init(shake256_ctx_t *ctx) {
    __builtin_memset(ctx, 0, sizeof(*ctx));
}

void shake256_absorb(shake256_ctx_t *ctx, const uint8_t *data, size_t len) {
    size_t pos = 0;
    while (pos < len) {
        size_t take = 136 - ctx->pos;
        if (take > len - pos) take = len - pos;
        __builtin_memcpy(ctx->buf + ctx->pos, data + pos, take);
        ctx->pos += take;
        pos += take;
        if (ctx->pos == 136) {
            absorb_block(ctx->st, ctx->buf);
            ctx->pos = 0;
        }
    }
}

void shake256_final(shake256_ctx_t *ctx) {
    __builtin_memset(ctx->buf + ctx->pos, 0, 136 - ctx->pos);
    ctx->buf[ctx->pos] ^= 0x1f;
    ctx->buf[135] ^= 0x80;
    absorb_block(ctx->st, ctx->buf);
    ctx->pos = 0;
    ctx->squeezing = 1;
}

void shake256_squeeze(shake256_ctx_t *ctx, uint8_t *out, size_t outlen) {
    if (!ctx->squeezing) shake256_final(ctx);
    size_t off = 0;
    while (off < outlen) {
        if (ctx->pos == 0) {
            for (int i = 0; i < 17; i++) {
                __builtin_memcpy(ctx->buf + i * 8, &ctx->st[i], 8);
            }
        }
        size_t take = 136 - ctx->pos;
        if (take > outlen - off) take = outlen - off;
        __builtin_memcpy(out + off, ctx->buf + ctx->pos, take);
        ctx->pos += take;
        off += take;
        if (ctx->pos == 136) {
            keccak_f1600(ctx->st);
            ctx->pos = 0;
        }
    }
}
