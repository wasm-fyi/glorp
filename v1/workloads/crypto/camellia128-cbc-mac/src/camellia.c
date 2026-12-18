#include "camellia.h"

/* RFC 3713 Section 2.4 SBOX1 (256 bytes) */
static const uint8_t SBOX1[256] = {
    112, 130,  44, 236, 179,  39, 192, 229, 228, 133,  87,  53, 234,  12, 174,  65,
     35, 239, 107, 147,  69,  25, 165,  33, 237,  14,  79,  78,  29, 101, 146, 189,
    134, 184, 175, 143, 124, 235,  31, 206,  62,  48, 220,  95,  94, 197,  11,  26,
    166, 225,  57, 202, 213,  71,  93,  61, 217,   1,  90, 214,  81,  86, 108,  77,
    139,  13, 154, 102, 251, 204, 176,  45, 116,  18,  43,  32, 240, 177, 132, 153,
    223,  76, 203, 194,  52, 126, 118,   5, 109, 183, 169,  49, 209,  23,   4, 215,
     20,  88,  58,  97, 222,  27,  17,  28,  50,  15, 156,  22,  83,  24, 242,  34,
    254,  68, 207, 178, 195, 181, 122, 145,  36,   8, 232, 168,  96, 252, 105,  80,
    170, 208, 160, 125, 161, 137,  98, 151,  84,  91,  30, 149, 224, 255, 100, 210,
     16, 196,   0,  72, 163, 247, 117, 219, 138,   3, 230, 218,   9,  63, 221, 148,
    135,  92, 131,   2, 205,  74, 144,  51, 115, 103, 246, 243, 157, 127, 191, 226,
     82, 155, 216,  38, 200,  55, 198,  59, 129, 150, 111,  75,  19, 190,  99,  46,
    233, 121, 167, 140, 159, 110, 188, 142,  41, 245, 249, 182,  47, 253, 180,  89,
    120, 152,   6, 106, 231,  70, 113, 186, 212,  37, 171,  66, 136, 162, 141, 250,
    114,   7, 185,  85, 248, 238, 172,  10,  54,  73,  42, 104,  60,  56, 241, 164,
     64,  40, 211, 123, 187, 201,  67, 193,  21, 227, 173, 244, 119, 199, 128, 158
};

static inline uint8_t rotl8(uint8_t x, unsigned n) {
    return (uint8_t)((x << n) | (x >> (8u - n)));
}

static inline uint32_t rotl32(uint32_t x, unsigned n) {
    return (x << n) | (x >> (32u - n));
}

static inline uint64_t load_be64(const uint8_t *p) {
    return ((uint64_t)p[0] << 56) | ((uint64_t)p[1] << 48) |
           ((uint64_t)p[2] << 40) | ((uint64_t)p[3] << 32) |
           ((uint64_t)p[4] << 24) | ((uint64_t)p[5] << 16) |
           ((uint64_t)p[6] << 8)  |  (uint64_t)p[7];
}

static inline void store_be64(uint8_t *p, uint64_t v) {
    p[0] = (uint8_t)(v >> 56);
    p[1] = (uint8_t)(v >> 48);
    p[2] = (uint8_t)(v >> 40);
    p[3] = (uint8_t)(v >> 32);
    p[4] = (uint8_t)(v >> 24);
    p[5] = (uint8_t)(v >> 16);
    p[6] = (uint8_t)(v >> 8);
    p[7] = (uint8_t)v;
}

static inline uint8_t sbox1(uint8_t x) { return SBOX1[x]; }
static inline uint8_t sbox2(uint8_t x) { return rotl8(SBOX1[x], 1); }
static inline uint8_t sbox3(uint8_t x) { return rotl8(SBOX1[x], 7); }
static inline uint8_t sbox4(uint8_t x) { return SBOX1[rotl8(x, 1)]; }

/* RFC 3713 F-function: S-layer + P-layer */
static uint64_t camellia_f(uint64_t f_in, uint64_t ke) {
    uint64_t x = f_in ^ ke;
    uint8_t t1 = (uint8_t)(x >> 56);
    uint8_t t2 = (uint8_t)(x >> 48);
    uint8_t t3 = (uint8_t)(x >> 40);
    uint8_t t4 = (uint8_t)(x >> 32);
    uint8_t t5 = (uint8_t)(x >> 24);
    uint8_t t6 = (uint8_t)(x >> 16);
    uint8_t t7 = (uint8_t)(x >> 8);
    uint8_t t8 = (uint8_t)x;

    t1 = sbox1(t1);
    t2 = sbox2(t2);
    t3 = sbox3(t3);
    t4 = sbox4(t4);
    t5 = sbox2(t5);
    t6 = sbox3(t6);
    t7 = sbox4(t7);
    t8 = sbox1(t8);

    uint8_t y1 = t1 ^ t3 ^ t4 ^ t6 ^ t7 ^ t8;
    uint8_t y2 = t1 ^ t2 ^ t4 ^ t5 ^ t7 ^ t8;
    uint8_t y3 = t1 ^ t2 ^ t3 ^ t5 ^ t6 ^ t8;
    uint8_t y4 = t2 ^ t3 ^ t4 ^ t5 ^ t6 ^ t7;
    uint8_t y5 = t1 ^ t2 ^ t6 ^ t7 ^ t8;
    uint8_t y6 = t2 ^ t3 ^ t5 ^ t7 ^ t8;
    uint8_t y7 = t3 ^ t4 ^ t5 ^ t6 ^ t8;
    uint8_t y8 = t1 ^ t4 ^ t5 ^ t6 ^ t7;

    return ((uint64_t)y1 << 56) | ((uint64_t)y2 << 48) |
           ((uint64_t)y3 << 40) | ((uint64_t)y4 << 32) |
           ((uint64_t)y5 << 24) | ((uint64_t)y6 << 16) |
           ((uint64_t)y7 << 8)  |  (uint64_t)y8;
}

/* RFC 3713 FL and FL^-1 functions */
static inline uint64_t camellia_fl(uint64_t fl_in, uint64_t ke) {
    uint32_t x1 = (uint32_t)(fl_in >> 32);
    uint32_t x2 = (uint32_t)fl_in;
    uint32_t k1 = (uint32_t)(ke >> 32);
    uint32_t k2 = (uint32_t)ke;

    x2 ^= rotl32(x1 & k1, 1);
    x1 ^= (x2 | k2);
    return ((uint64_t)x1 << 32) | (uint64_t)x2;
}

static inline uint64_t camellia_fl_inv(uint64_t fl_in, uint64_t ke) {
    uint32_t y1 = (uint32_t)(fl_in >> 32);
    uint32_t y2 = (uint32_t)fl_in;
    uint32_t k1 = (uint32_t)(ke >> 32);
    uint32_t k2 = (uint32_t)ke;

    y1 ^= (y2 | k2);
    y2 ^= rotl32(y1 & k1, 1);
    return ((uint64_t)y1 << 32) | (uint64_t)y2;
}

/* Rotate a 128-bit big-endian pair (hi, lo) left by n bits (0 <= n < 128) */
static inline void rotl128(uint64_t hi, uint64_t lo, unsigned n, uint64_t *out_hi, uint64_t *out_lo) {
    if (n == 0) {
        *out_hi = hi;
        *out_lo = lo;
    } else if (n < 64) {
        *out_hi = (hi << n) | (lo >> (64u - n));
        *out_lo = (lo << n) | (hi >> (64u - n));
    } else if (n == 64) {
        *out_hi = lo;
        *out_lo = hi;
    } else {
        unsigned m = n - 64u;
        *out_hi = (lo << m) | (hi >> (64u - m));
        *out_lo = (hi << m) | (lo >> (64u - m));
    }
}

void camellia128_init(Camellia128Ctx *ctx, const uint8_t key[16]) {
    static const uint64_t SIGMA1 = 0xA09E667F3BCC908BULL;
    static const uint64_t SIGMA2 = 0xB67AE8584CAA73B2ULL;
    static const uint64_t SIGMA3 = 0xC6EF372FE94F82BEULL;
    static const uint64_t SIGMA4 = 0x54FF53A5F1D36F1CULL;

    uint64_t kl_h = load_be64(key);
    uint64_t kl_l = load_be64(key + 8);

    uint64_t d1 = kl_h;
    uint64_t d2 = kl_l;

    d2 ^= camellia_f(d1, SIGMA1);
    d1 ^= camellia_f(d2, SIGMA2);
    d1 ^= kl_h;
    d2 ^= kl_l;
    d2 ^= camellia_f(d1, SIGMA3);
    d1 ^= camellia_f(d2, SIGMA4);

    uint64_t ka_h = d1;
    uint64_t ka_l = d2;

    uint64_t t_h, t_l;
    ctx->kw1 = kl_h;
    ctx->kw2 = kl_l;
    ctx->k[0] = ka_h;
    ctx->k[1] = ka_l;

    rotl128(kl_h, kl_l, 15, &ctx->k[2], &ctx->k[3]);
    rotl128(ka_h, ka_l, 15, &ctx->k[4], &ctx->k[5]);
    rotl128(ka_h, ka_l, 30, &ctx->ke1, &ctx->ke2);
    rotl128(kl_h, kl_l, 45, &ctx->k[6], &ctx->k[7]);

    rotl128(ka_h, ka_l, 45, &t_h, &t_l);
    ctx->k[8] = t_h;

    rotl128(kl_h, kl_l, 60, &t_h, &t_l);
    ctx->k[9] = t_l;

    rotl128(ka_h, ka_l, 60, &ctx->k[10], &ctx->k[11]);
    rotl128(kl_h, kl_l, 77, &ctx->ke3, &ctx->ke4);
    rotl128(kl_h, kl_l, 94, &ctx->k[12], &ctx->k[13]);
    rotl128(ka_h, ka_l, 94, &ctx->k[14], &ctx->k[15]);
    rotl128(kl_h, kl_l, 111, &ctx->k[16], &ctx->k[17]);
    rotl128(ka_h, ka_l, 111, &ctx->kw3, &ctx->kw4);
}

void camellia128_encrypt_block(const Camellia128Ctx *ctx, const uint8_t in[16], uint8_t out[16]) {
    uint64_t d1 = load_be64(in) ^ ctx->kw1;
    uint64_t d2 = load_be64(in + 8) ^ ctx->kw2;

    /* Rounds 1..6 */
    d2 ^= camellia_f(d1, ctx->k[0]);
    d1 ^= camellia_f(d2, ctx->k[1]);
    d2 ^= camellia_f(d1, ctx->k[2]);
    d1 ^= camellia_f(d2, ctx->k[3]);
    d2 ^= camellia_f(d1, ctx->k[4]);
    d1 ^= camellia_f(d2, ctx->k[5]);

    /* FL / FL^-1 layer 1 */
    d1 = camellia_fl(d1, ctx->ke1);
    d2 = camellia_fl_inv(d2, ctx->ke2);

    /* Rounds 7..12 */
    d2 ^= camellia_f(d1, ctx->k[6]);
    d1 ^= camellia_f(d2, ctx->k[7]);
    d2 ^= camellia_f(d1, ctx->k[8]);
    d1 ^= camellia_f(d2, ctx->k[9]);
    d2 ^= camellia_f(d1, ctx->k[10]);
    d1 ^= camellia_f(d2, ctx->k[11]);

    /* FL / FL^-1 layer 2 */
    d1 = camellia_fl(d1, ctx->ke3);
    d2 = camellia_fl_inv(d2, ctx->ke4);

    /* Rounds 13..18 */
    d2 ^= camellia_f(d1, ctx->k[12]);
    d1 ^= camellia_f(d2, ctx->k[13]);
    d2 ^= camellia_f(d1, ctx->k[14]);
    d1 ^= camellia_f(d2, ctx->k[15]);
    d2 ^= camellia_f(d1, ctx->k[16]);
    d1 ^= camellia_f(d2, ctx->k[17]);

    /* Final swap & post-whitening */
    d2 ^= ctx->kw3;
    d1 ^= ctx->kw4;

    store_be64(out, d2);
    store_be64(out + 8, d1);
}

void camellia128_decrypt_block(const Camellia128Ctx *ctx, const uint8_t in[16], uint8_t out[16]) {
    uint64_t d1 = load_be64(in) ^ ctx->kw3;
    uint64_t d2 = load_be64(in + 8) ^ ctx->kw4;

    /* Reverse rounds 18..13 */
    d2 ^= camellia_f(d1, ctx->k[17]);
    d1 ^= camellia_f(d2, ctx->k[16]);
    d2 ^= camellia_f(d1, ctx->k[15]);
    d1 ^= camellia_f(d2, ctx->k[14]);
    d2 ^= camellia_f(d1, ctx->k[13]);
    d1 ^= camellia_f(d2, ctx->k[12]);

    /* Inverse FL / FL^-1 layer 2 */
    d1 = camellia_fl(d1, ctx->ke4);
    d2 = camellia_fl_inv(d2, ctx->ke3);

    /* Reverse rounds 12..7 */
    d2 ^= camellia_f(d1, ctx->k[11]);
    d1 ^= camellia_f(d2, ctx->k[10]);
    d2 ^= camellia_f(d1, ctx->k[9]);
    d1 ^= camellia_f(d2, ctx->k[8]);
    d2 ^= camellia_f(d1, ctx->k[7]);
    d1 ^= camellia_f(d2, ctx->k[6]);

    /* Inverse FL / FL^-1 layer 1 */
    d1 = camellia_fl(d1, ctx->ke2);
    d2 = camellia_fl_inv(d2, ctx->ke1);

    /* Reverse rounds 6..1 */
    d2 ^= camellia_f(d1, ctx->k[5]);
    d1 ^= camellia_f(d2, ctx->k[4]);
    d2 ^= camellia_f(d1, ctx->k[3]);
    d1 ^= camellia_f(d2, ctx->k[2]);
    d2 ^= camellia_f(d1, ctx->k[1]);
    d1 ^= camellia_f(d2, ctx->k[0]);

    /* Final swap & pre-whitening */
    d2 ^= ctx->kw1;
    d1 ^= ctx->kw2;

    store_be64(out, d2);
    store_be64(out + 8, d1);
}
