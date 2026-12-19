#include "shake256.hpp"

namespace slh {

static constexpr uint64_t KECCAK_RC[24] = {
    0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL, 0x8000000080008000ULL,
    0x000000000000808bULL, 0x0000000080000001ULL, 0x8000000080008081ULL, 0x8000000000008009ULL,
    0x000000000000008aULL, 0x0000000000000088ULL, 0x0000000080008009ULL, 0x000000008000000aULL,
    0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL, 0x8000000000008003ULL,
    0x8000000000008002ULL, 0x8000000000000080ULL, 0x000000000000800aULL, 0x800000008000000aULL,
    0x8000000080008081ULL, 0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL
};

static constexpr uint8_t KECCAK_ROT[24] = {
    1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14,
    27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44
};

static constexpr uint8_t KECCAK_PILN[24] = {
    10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4,
    15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1
};

static inline uint64_t rotl64(uint64_t x, uint8_t s) {
    return (x << s) | (x >> (64 - s));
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
            st[j] = rotl64(t, KECCAK_ROT[i]);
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

static inline void xor_block(uint64_t state[25], const uint8_t* blk) {
    for (size_t i = 0; i < 17; i++) {
        uint64_t w = 0;
        for (size_t b = 0; b < 8; b++) {
            w |= static_cast<uint64_t>(blk[i * 8 + b]) << (b * 8);
        }
        state[i] ^= w;
    }
}

void shake256_init(ShakeCtx& ctx) {
    memset(ctx.state, 0, sizeof(ctx.state));
    memset(ctx.buf, 0, sizeof(ctx.buf));
    ctx.pos = 0;
}

void shake256_absorb(ShakeCtx& ctx, const uint8_t* data, size_t len) {
    size_t i = 0;
    if (ctx.pos > 0) {
        size_t need = 136 - ctx.pos;
        size_t take = len < need ? len : need;
        memcpy(ctx.buf + ctx.pos, data, take);
        ctx.pos += take;
        i += take;
        if (ctx.pos == 136) {
            xor_block(ctx.state, ctx.buf);
            keccak_f1600(ctx.state);
            ctx.pos = 0;
        }
    }
    while (i + 136 <= len) {
        xor_block(ctx.state, data + i);
        keccak_f1600(ctx.state);
        i += 136;
    }
    if (i < len) {
        size_t rem = len - i;
        memcpy(ctx.buf, data + i, rem);
        ctx.pos = rem;
    }
}

void shake256_finalize(ShakeCtx& ctx) {
    memset(ctx.buf + ctx.pos, 0, 136 - ctx.pos);
    ctx.buf[ctx.pos] ^= 0x1f;
    ctx.buf[135] ^= 0x80;
    xor_block(ctx.state, ctx.buf);
    keccak_f1600(ctx.state);
    ctx.pos = 0;
}

void shake256_squeeze(ShakeCtx& ctx, uint8_t* out, size_t out_len) {
    size_t offset = 0;
    while (offset < out_len) {
        if (ctx.pos == 136) {
            keccak_f1600(ctx.state);
            ctx.pos = 0;
        }
        size_t avail = 136 - ctx.pos;
        size_t take = (out_len - offset) < avail ? (out_len - offset) : avail;
        for (size_t i = 0; i < take; i++) {
            size_t idx = ctx.pos + i;
            out[offset + i] = static_cast<uint8_t>(ctx.state[idx >> 3] >> ((idx & 7) * 8));
        }
        ctx.pos += take;
        offset += take;
    }
}

void prf(const uint8_t* pk_seed, const uint8_t* sk_seed, const Adrs& adrs, uint8_t* out) {
    ShakeCtx ctx;
    shake256_init(ctx);
    shake256_absorb(ctx, pk_seed, N);
    shake256_absorb(ctx, adrs.bytes, 32);
    shake256_absorb(ctx, sk_seed, N);
    shake256_finalize(ctx);
    shake256_squeeze(ctx, out, N);
}

void prf_msg(const uint8_t* sk_prf, const uint8_t* opt_rand, const uint8_t* msg, size_t msg_len, uint8_t* out) {
    ShakeCtx ctx;
    shake256_init(ctx);
    shake256_absorb(ctx, sk_prf, N);
    shake256_absorb(ctx, opt_rand, N);
    shake256_absorb(ctx, msg, msg_len);
    shake256_finalize(ctx);
    shake256_squeeze(ctx, out, N);
}

void h_msg(const uint8_t* r, const uint8_t* pk_seed, const uint8_t* pk_root, const uint8_t* msg, size_t msg_len, uint8_t* out, size_t out_len) {
    ShakeCtx ctx;
    shake256_init(ctx);
    shake256_absorb(ctx, r, N);
    shake256_absorb(ctx, pk_seed, N);
    shake256_absorb(ctx, pk_root, N);
    shake256_absorb(ctx, msg, msg_len);
    shake256_finalize(ctx);
    shake256_squeeze(ctx, out, out_len);
}

void hash_f(const uint8_t* pk_seed, const Adrs& adrs, const uint8_t* m1, uint8_t* out) {
    ShakeCtx ctx;
    shake256_init(ctx);
    shake256_absorb(ctx, pk_seed, N);
    shake256_absorb(ctx, adrs.bytes, 32);
    shake256_absorb(ctx, m1, N);
    shake256_finalize(ctx);
    shake256_squeeze(ctx, out, N);
}

void hash_h(const uint8_t* pk_seed, const Adrs& adrs, const uint8_t* m1, const uint8_t* m2, uint8_t* out) {
    ShakeCtx ctx;
    shake256_init(ctx);
    shake256_absorb(ctx, pk_seed, N);
    shake256_absorb(ctx, adrs.bytes, 32);
    shake256_absorb(ctx, m1, N);
    shake256_absorb(ctx, m2, N);
    shake256_finalize(ctx);
    shake256_squeeze(ctx, out, N);
}

void hash_tl(const uint8_t* pk_seed, const Adrs& adrs, const uint8_t* m_in, size_t m_blocks, uint8_t* out) {
    ShakeCtx ctx;
    shake256_init(ctx);
    shake256_absorb(ctx, pk_seed, N);
    shake256_absorb(ctx, adrs.bytes, 32);
    shake256_absorb(ctx, m_in, m_blocks * N);
    shake256_finalize(ctx);
    shake256_squeeze(ctx, out, N);
}

static const TweakOps SHAKE_TWEAK_OPS = {
    &hash_f,
    &hash_h,
    &hash_tl,
    &prf
};

const TweakOps* get_shake_tweak_ops() {
    return &SHAKE_TWEAK_OPS;
}

} // namespace slh
