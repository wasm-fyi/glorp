#include "shake256.hpp"
#include "falcon_params.hpp"
#include <string.h>

namespace falcon {

static inline uint64_t rotl64(uint64_t x, unsigned r) {
    return (x << r) | (x >> (64 - r));
}

static inline uint32_t rotl32(uint32_t x, unsigned r) {
    return (x << r) | (x >> (32 - r));
}

static constexpr uint64_t KECCAK_RC[24] = {
    0x0000000000000001ULL, 0x0000000000008082ULL, 0x800000000000808aULL,
    0x8000000080008000ULL, 0x000000000000808bULL, 0x0000000080000001ULL,
    0x8000000080008081ULL, 0x8000000000008009ULL, 0x000000000000008aULL,
    0x0000000000000088ULL, 0x0000000080008009ULL, 0x000000008000000aULL,
    0x000000008000808bULL, 0x800000000000008bULL, 0x8000000000008089ULL,
    0x8000000000008003ULL, 0x8000000000008002ULL, 0x8000000000000080ULL,
    0x000000000000800aULL, 0x800000008000000aULL, 0x8000000080008081ULL,
    0x8000000000008080ULL, 0x0000000080000001ULL, 0x8000000080008008ULL,
};

static constexpr uint8_t KECCAK_RHO[24] = {
    1, 3, 6, 10, 15, 21, 28, 36, 45, 55, 2, 14,
    27, 41, 56, 8, 25, 43, 62, 18, 39, 61, 20, 44
};

static constexpr uint8_t KECCAK_PI[24] = {
    10, 7, 11, 17, 18, 3, 5, 16, 8, 21, 24, 4,
    15, 23, 19, 13, 12, 2, 20, 14, 22, 9, 6, 1
};

static void keccak_f1600(uint64_t A[25]) {
    uint64_t C[5], D[5];
    for (int round = 0; round < 24; round++) {
        // Theta
        for (int x = 0; x < 5; x++) {
            C[x] = A[x] ^ A[x + 5] ^ A[x + 10] ^ A[x + 15] ^ A[x + 20];
        }
        for (int x = 0; x < 5; x++) {
            D[x] = C[(x + 4) % 5] ^ rotl64(C[(x + 1) % 5], 1);
            for (int y = 0; y < 25; y += 5) {
                A[x + y] ^= D[x];
            }
        }
        // Rho and Pi
        uint64_t cur = A[1];
        for (int i = 0; i < 24; i++) {
            int j = KECCAK_PI[i];
            uint64_t tmp = A[j];
            A[j] = rotl64(cur, KECCAK_RHO[i]);
            cur = tmp;
        }
        // Chi
        for (int y = 0; y < 25; y += 5) {
            uint64_t t0 = A[y + 0], t1 = A[y + 1], t2 = A[y + 2], t3 = A[y + 3], t4 = A[y + 4];
            A[y + 0] = t0 ^ ((~t1) & t2);
            A[y + 1] = t1 ^ ((~t2) & t3);
            A[y + 2] = t2 ^ ((~t3) & t4);
            A[y + 3] = t3 ^ ((~t4) & t0);
            A[y + 4] = t4 ^ ((~t0) & t1);
        }
        // Iota
        A[0] ^= KECCAK_RC[round];
    }
}

void shake256_init(Shake256Ctx *ctx) {
    memset(ctx->st, 0, sizeof(ctx->st));
    ctx->dptr = 0;
    ctx->flipped = false;
}

void shake256_inject(Shake256Ctx *ctx, const uint8_t *data, size_t len) {
    static constexpr size_t RATE = 136;
    uint8_t *st_bytes = reinterpret_cast<uint8_t *>(ctx->st);
    size_t dptr = ctx->dptr;
    while (len > 0) {
        size_t chunk = RATE - dptr;
        if (chunk > len) chunk = len;
        for (size_t i = 0; i < chunk; i++) {
            st_bytes[dptr + i] ^= data[i];
        }
        data += chunk;
        len -= chunk;
        dptr += chunk;
        if (FALCON_UNLIKELY(dptr == RATE)) {
            keccak_f1600(ctx->st);
            dptr = 0;
        }
    }
    ctx->dptr = dptr;
}

void shake256_flip(Shake256Ctx *ctx) {
    static constexpr size_t RATE = 136;
    uint8_t *st_bytes = reinterpret_cast<uint8_t *>(ctx->st);
    st_bytes[ctx->dptr] ^= 0x1f;
    st_bytes[RATE - 1] ^= 0x80;
    keccak_f1600(ctx->st);
    ctx->dptr = 0;
    ctx->flipped = true;
}

void shake256_extract(Shake256Ctx *ctx, uint8_t *out, size_t len) {
    static constexpr size_t RATE = 136;
    if (FALCON_UNLIKELY(!ctx->flipped)) {
        shake256_flip(ctx);
    }
    const uint8_t *st_bytes = reinterpret_cast<const uint8_t *>(ctx->st);
    size_t dptr = ctx->dptr;
    while (len > 0) {
        if (FALCON_UNLIKELY(dptr == RATE)) {
            keccak_f1600(ctx->st);
            dptr = 0;
        }
        size_t chunk = RATE - dptr;
        if (chunk > len) chunk = len;
        memcpy(out, st_bytes + dptr, chunk);
        out += chunk;
        len -= chunk;
        dptr += chunk;
    }
    ctx->dptr = dptr;
}

static inline void chacha_qr(uint32_t &a, uint32_t &b, uint32_t &c, uint32_t &d) {
    a += b; d = rotl32(d ^ a, 16);
    c += d; b = rotl32(b ^ c, 12);
    a += b; d = rotl32(d ^ a, 8);
    c += d; b = rotl32(b ^ c, 7);
}

void prng_init(FalconPrng *p, Shake256Ctx *seed_src) {
    uint8_t tmp[56];
    shake256_extract(seed_src, tmp, sizeof(tmp));
    memset(p->state_d, 0, sizeof(p->state_d));
    memcpy(p->state_d, tmp, sizeof(tmp));
    prng_refill(p);
}

void prng_refill(FalconPrng *p) {
    static constexpr uint32_t CW[4] = {
        0x61707865u, 0x3320646eu, 0x79622d32u, 0x6b206574u
    };
    uint32_t *sd = reinterpret_cast<uint32_t *>(p->state_d);
    uint64_t cc = static_cast<uint64_t>(sd[12]) | (static_cast<uint64_t>(sd[13]) << 32);

    // Generate 8 interleaved 64-byte ChaCha20 blocks (512 bytes)
    for (size_t blk = 0; blk < 8; blk++) {
        uint32_t s[16];
        s[0] = CW[0]; s[1] = CW[1]; s[2] = CW[2]; s[3] = CW[3];
        for (int i = 0; i < 8; i++) s[4 + i] = sd[i];
        s[12] = static_cast<uint32_t>(cc);
        s[13] = static_cast<uint32_t>(cc >> 32);
        s[14] = sd[10];
        s[15] = sd[11];
        cc++;

        uint32_t w[16];
        memcpy(w, s, sizeof(w));
        for (int r = 0; r < 10; r++) {
            chacha_qr(w[0], w[4], w[8],  w[12]);
            chacha_qr(w[1], w[5], w[9],  w[13]);
            chacha_qr(w[2], w[6], w[10], w[14]);
            chacha_qr(w[3], w[7], w[11], w[15]);
            chacha_qr(w[0], w[5], w[10], w[15]);
            chacha_qr(w[1], w[6], w[11], w[12]);
            chacha_qr(w[2], w[7], w[8],  w[13]);
            chacha_qr(w[3], w[4], w[9],  w[14]);
        }
        uint8_t *dst = p->buf + (blk << 6);
        for (int i = 0; i < 16; i++) {
            uint32_t v = w[i] + s[i];
            dst[i * 4 + 0] = static_cast<uint8_t>(v);
            dst[i * 4 + 1] = static_cast<uint8_t>(v >> 8);
            dst[i * 4 + 2] = static_cast<uint8_t>(v >> 16);
            dst[i * 4 + 3] = static_cast<uint8_t>(v >> 24);
        }
    }
    sd[12] = static_cast<uint32_t>(cc);
    sd[13] = static_cast<uint32_t>(cc >> 32);
    p->ptr = 0;
}

uint64_t prng_get_u64(FalconPrng *p) {
    if (FALCON_UNLIKELY(p->ptr > sizeof(p->buf) - 8)) {
        prng_refill(p);
    }
    uint64_t v;
    memcpy(&v, p->buf + p->ptr, sizeof(v));
    p->ptr += 8;
    return v;
}

uint8_t prng_get_u8(FalconPrng *p) {
    if (FALCON_UNLIKELY(p->ptr >= sizeof(p->buf))) {
        prng_refill(p);
    }
    return p->buf[p->ptr++];
}

void hash_to_point(Shake256Ctx *sc, uint16_t *c, int n) {
    int i = 0;
    while (i < n) {
        uint8_t buf[2];
        shake256_extract(sc, buf, 2);
        uint32_t w = (static_cast<uint32_t>(buf[0]) << 8) | static_cast<uint32_t>(buf[1]);
        // Rejection sampling below 5 * 12289 = 61445
        if (FALCON_LIKELY(w < 61445u)) {
            while (w >= Q) w -= Q;
            c[i++] = static_cast<uint16_t>(w);
        }
    }
}

} // namespace falcon
