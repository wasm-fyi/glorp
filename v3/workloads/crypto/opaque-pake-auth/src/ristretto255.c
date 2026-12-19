#include "ristretto255.h"
#include "monocypher.h"
#include "monocypher-ed25519.h"
#include <string.h>

static const uint64_t MASK51 = (1ULL << 51) - 1ULL;

static const fe25519 FE_ZERO = {{ 0, 0, 0, 0, 0 }};
static const fe25519 FE_ONE  = {{ 1, 0, 0, 0, 0 }};
static const fe25519 FE_D = {{ 0x34dca135978a3ULL, 0x1a8283b156ebdULL, 0x5e7a26001c029ULL, 0x739c663a03cbbULL, 0x52036cee2b6ffULL }};
static const fe25519 FE_SQRT_M1 = {{ 0x61b274a0ea0b0ULL, 0x0d5a5fc8f189dULL, 0x7ef5e9cbd0c60ULL, 0x78595a6804c9eULL, 0x2b8324804fc1dULL }};
static const fe25519 FE_INVSQRT_A_MINUS_D = {{ 0x0fdaa805d40eaULL, 0x2eb482e57d339ULL, 0x007610274bc58ULL, 0x6510b613dc8ffULL, 0x786c8905cfaffULL }};
static const fe25519 FE_SQRT_AD_MINUS_ONE = {{ 0x0095fb684d1d2ULL, 0x67c90f568502dULL, 0x028b8094189c7ULL, 0x3a9f861819b67ULL, 0x4896ce40d47cbULL }};
static const fe25519 FE_ONE_MINUS_D_SQ = {{ 0x409c1945fc176ULL, 0x719abc6a1fc4fULL, 0x1c37f90b20684ULL, 0x06bccca55eedfULL, 0x029072a8b2b3eULL }};
static const fe25519 FE_D_MINUS_ONE_SQ = {{ 0x55aaa44ed4d20ULL, 0x59603c3332635ULL, 0x26d3baf4a7928ULL, 0x120a66e6997a9ULL, 0x5968b37af66c2ULL }};
static const fe25519 FE_BASE_X = {{ 0x62d608f25d51aULL, 0x412a4b4f6592aULL, 0x75b7171a4b31dULL, 0x1ff60527118feULL, 0x216936d3cd6e5ULL }};
static const fe25519 FE_BASE_Y = {{ 0x6666666666658ULL, 0x4ccccccccccccULL, 0x1999999999999ULL, 0x3333333333333ULL, 0x6666666666666ULL }};
static const fe25519 FE_BASE_T = {{ 0x68ab3a5b7dda3ULL, 0x00eea2a5eadbbULL, 0x2af8df483c27eULL, 0x332b375274732ULL, 0x67875f0fd78b7ULL }};

static inline void fe_carry(fe25519 *h) {
    uint64_t c;
    c = h->v[0] >> 51; h->v[0] &= MASK51; h->v[1] += c;
    c = h->v[1] >> 51; h->v[1] &= MASK51; h->v[2] += c;
    c = h->v[2] >> 51; h->v[2] &= MASK51; h->v[3] += c;
    c = h->v[3] >> 51; h->v[3] &= MASK51; h->v[4] += c;
    c = h->v[4] >> 51; h->v[4] &= MASK51; h->v[0] += c * 19ULL;
    c = h->v[0] >> 51; h->v[0] &= MASK51; h->v[1] += c;
}

static inline void fe_add(fe25519 *out, const fe25519 *a, const fe25519 *b) {
    for (int i = 0; i < 5; i++) out->v[i] = a->v[i] + b->v[i];
    fe_carry(out);
}

static inline void fe_sub(fe25519 *out, const fe25519 *a, const fe25519 *b) {
    /* Add 2*p to keep all limbs non-negative */
    static const uint64_t p2[5] = {
        2ULL * 0x7ffffffffffedULL,
        2ULL * 0x7ffffffffffffULL,
        2ULL * 0x7ffffffffffffULL,
        2ULL * 0x7ffffffffffffULL,
        2ULL * 0x7ffffffffffffULL
    };
    for (int i = 0; i < 5; i++) out->v[i] = a->v[i] + p2[i] - b->v[i];
    fe_carry(out);
}

static inline void fe_neg(fe25519 *out, const fe25519 *a) {
    fe_sub(out, &FE_ZERO, a);
}

static inline __uint128_t mul64_128(uint64_t a, uint64_t b) {
    uint64_t a0 = (uint32_t)a, a1 = a >> 32;
    uint64_t b0 = (uint32_t)b, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    __uint128_t res = (__uint128_t)p00 + (((__uint128_t)p01 + (__uint128_t)p10) << 32) + ((__uint128_t)p11 << 64);
    return res;
}

static void fe_mul(fe25519 *out, const fe25519 *a, const fe25519 *b) {
    uint64_t a0 = a->v[0], a1 = a->v[1], a2 = a->v[2], a3 = a->v[3], a4 = a->v[4];
    uint64_t b0 = b->v[0], b1 = b->v[1], b2 = b->v[2], b3 = b->v[3], b4 = b->v[4];
    uint64_t b1_19 = b1 * 19ULL, b2_19 = b2 * 19ULL, b3_19 = b3 * 19ULL, b4_19 = b4 * 19ULL;

    __uint128_t t0 = mul64_128(a0,b0) + mul64_128(a1,b4_19) + mul64_128(a2,b3_19) + mul64_128(a3,b2_19) + mul64_128(a4,b1_19);
    __uint128_t t1 = mul64_128(a0,b1) + mul64_128(a1,b0)    + mul64_128(a2,b4_19) + mul64_128(a3,b3_19) + mul64_128(a4,b2_19);
    __uint128_t t2 = mul64_128(a0,b2) + mul64_128(a1,b1)    + mul64_128(a2,b0)    + mul64_128(a3,b4_19) + mul64_128(a4,b3_19);
    __uint128_t t3 = mul64_128(a0,b3) + mul64_128(a1,b2)    + mul64_128(a2,b1)    + mul64_128(a3,b0)    + mul64_128(a4,b4_19);
    __uint128_t t4 = mul64_128(a0,b4) + mul64_128(a1,b3)    + mul64_128(a2,b2)    + mul64_128(a3,b1)    + mul64_128(a4,b0);

    uint64_t r0 = (uint64_t)(t0 & MASK51); t1 += t0 >> 51;
    uint64_t r1 = (uint64_t)(t1 & MASK51); t2 += t1 >> 51;
    uint64_t r2 = (uint64_t)(t2 & MASK51); t3 += t2 >> 51;
    uint64_t r3 = (uint64_t)(t3 & MASK51); t4 += t3 >> 51;
    uint64_t r4 = (uint64_t)(t4 & MASK51);
    r0 += (uint64_t)(t4 >> 51) * 19ULL;

    out->v[0] = r0 & MASK51;
    out->v[1] = r1 + (r0 >> 51);
    out->v[2] = r2;
    out->v[3] = r3;
    out->v[4] = r4;
    fe_carry(out);
}

static inline void fe_sq(fe25519 *out, const fe25519 *a) {
    fe_mul(out, a, a);
}

static void fe_reduce_canon(fe25519 *h) {
    fe_carry(h);
    uint64_t t[5];
    for (int i = 0; i < 5; i++) t[i] = h->v[i];

    /* Subtract p = 2^255 - 19: add 19, propagate carry, check bit 51 of limb 4 */
    uint64_t q = (t[0] + 19ULL) >> 51;
    q = (t[1] + q) >> 51;
    q = (t[2] + q) >> 51;
    q = (t[3] + q) >> 51;
    q = (t[4] + q) >> 51;

    t[0] += 19ULL * q;
    uint64_t c = t[0] >> 51; t[0] &= MASK51;
    t[1] += c; c = t[1] >> 51; t[1] &= MASK51;
    t[2] += c; c = t[2] >> 51; t[2] &= MASK51;
    t[3] += c; c = t[3] >> 51; t[3] &= MASK51;
    t[4] = (t[4] + c) & MASK51;

    for (int i = 0; i < 5; i++) h->v[i] = t[i];
}

static void fe_to_bytes(uint8_t out[32], const fe25519 *a) {
    fe25519 h = *a;
    fe_reduce_canon(&h);
    __uint128_t acc = 0;
    int bits = 0;
    int pos = 0;
    for (int i = 0; i < 5; i++) {
        acc |= ((__uint128_t)h.v[i]) << bits;
        bits += 51;
        while (bits >= 8 && pos < 32) {
            out[pos++] = (uint8_t)(acc & 0xffu);
            acc >>= 8;
            bits -= 8;
        }
    }
    if (pos < 32) out[pos] = (uint8_t)(acc & 0xffu);
}

static void fe_from_bytes_masked(fe25519 *out, const uint8_t in[32]) {
    uint64_t w[4];
    memcpy(w, in, 32);
    w[3] &= ~(1ULL << 63); /* mask bit 255 */
    out->v[0] = w[0] & MASK51;
    out->v[1] = ((w[0] >> 51) | (w[1] << 13)) & MASK51;
    out->v[2] = ((w[1] >> 38) | (w[2] << 26)) & MASK51;
    out->v[3] = ((w[2] >> 25) | (w[3] << 39)) & MASK51;
    out->v[4] = (w[3] >> 12) & MASK51;
}

static inline void fe_cmov(fe25519 *f, const fe25519 *g, uint64_t cond) {
    uint64_t mask = 0ULL - (cond & 1ULL);
    for (int i = 0; i < 5; i++) {
        f->v[i] ^= mask & (f->v[i] ^ g->v[i]);
    }
}

static inline uint64_t fe_is_zero(const fe25519 *a) {
    uint8_t s[32];
    fe_to_bytes(s, a);
    uint8_t d = 0;
    for (int i = 0; i < 32; i++) d |= s[i];
    return (uint64_t)((((uint32_t)d - 1u) >> 8) & 1u);
}

static inline uint64_t fe_is_negative(const fe25519 *a) {
    uint8_t s[32];
    fe_to_bytes(s, a);
    return (uint64_t)(s[0] & 1u);
}

static inline void fe_abs(fe25519 *out, const fe25519 *a) {
    fe25519 neg;
    fe_neg(&neg, a);
    *out = *a;
    fe_cmov(out, &neg, fe_is_negative(a));
}

/* Computes x^((p - 5) / 8) */
static void fe_pow22523(fe25519 *out, const fe25519 *z) {
    fe25519 t0, t1, t2;
    fe_sq(&t0, z);
    fe_sq(&t1, &t0);
    fe_sq(&t1, &t1);
    fe_mul(&t1, z, &t1);
    fe_mul(&t0, &t0, &t1);
    fe_sq(&t0, &t0);
    fe_mul(&t0, &t1, &t0);
    fe_sq(&t1, &t0);
    for (int i = 1; i < 5; i++) fe_sq(&t1, &t1);
    fe_mul(&t0, &t1, &t0);
    fe_sq(&t1, &t0);
    for (int i = 1; i < 10; i++) fe_sq(&t1, &t1);
    fe_mul(&t1, &t1, &t0);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 20; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t1, &t1);
    for (int i = 1; i < 10; i++) fe_sq(&t1, &t1);
    fe_mul(&t0, &t1, &t0);
    fe_sq(&t1, &t0);
    for (int i = 1; i < 50; i++) fe_sq(&t1, &t1);
    fe_mul(&t1, &t1, &t0);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 100; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t1, &t1);
    for (int i = 1; i < 50; i++) fe_sq(&t1, &t1);
    fe_mul(&t0, &t1, &t0);
    fe_sq(&t0, &t0);
    fe_sq(&t0, &t0);
    fe_mul(out, &t0, z);
}

/* RFC 9496 SQRT_RATIO_M1(u, v) */
static uint64_t sqrt_ratio_m1(fe25519 *r, const fe25519 *u, const fe25519 *v) {
    fe25519 v3, v7, uv3, uv7, r0, check, u_neg, u_m1, r_m1;
    fe_sq(&v3, v);
    fe_mul(&v3, &v3, v);
    fe_sq(&v7, &v3);
    fe_mul(&v7, &v7, v);

    fe_mul(&uv3, u, &v3);
    fe_mul(&uv7, u, &v7);
    fe_pow22523(&r0, &uv7);
    fe_mul(&r0, &uv3, &r0);

    fe_sq(&check, &r0);
    fe_mul(&check, v, &check);

    fe_neg(&u_neg, u);
    fe25519 diff;
    fe_sub(&diff, &check, u);
    uint64_t correct_sign = fe_is_zero(&diff);

    fe_sub(&diff, &check, &u_neg);
    uint64_t flipped_sign = fe_is_zero(&diff);

    fe_mul(&u_m1, &u_neg, &FE_SQRT_M1);
    fe_sub(&diff, &check, &u_m1);
    uint64_t flipped_i = fe_is_zero(&diff);

    fe_mul(&r_m1, &r0, &FE_SQRT_M1);
    fe_cmov(&r0, &r_m1, flipped_sign | flipped_i);

    fe_abs(r, &r0);
    return correct_sign | flipped_sign;
}

static void ge_add(ge25519_p3 *out, const ge25519_p3 *p, const ge25519_p3 *q) {
    fe25519 ypx, ymx, ypqx, ymqx, a, b, c, d, e, f, g, h;
    fe_sub(&ymx, &p->Y, &p->X);
    fe_sub(&ymqx, &q->Y, &q->X);
    fe_mul(&a, &ymx, &ymqx);

    fe_add(&ypx, &p->Y, &p->X);
    fe_add(&ypqx, &q->Y, &q->X);
    fe_mul(&b, &ypx, &ypqx);

    fe_mul(&c, &p->T, &q->T);
    fe_mul(&c, &c, &FE_D);
    fe_add(&c, &c, &c);

    fe_mul(&d, &p->Z, &q->Z);
    fe_add(&d, &d, &d);

    fe_sub(&e, &b, &a);
    fe_sub(&f, &d, &c);
    fe_add(&g, &d, &c);
    fe_add(&h, &b, &a);

    fe_mul(&out->X, &e, &f);
    fe_mul(&out->Y, &g, &h);
    fe_mul(&out->T, &e, &h);
    fe_mul(&out->Z, &f, &g);
}

static void ge_dbl(ge25519_p3 *out, const ge25519_p3 *p) {
    fe25519 a, b, c, d, e, f, g, h, xpy;
    fe_sq(&a, &p->X);
    fe_sq(&b, &p->Y);
    fe_sq(&c, &p->Z);
    fe_add(&c, &c, &c);
    fe_neg(&d, &a);
    fe_add(&xpy, &p->X, &p->Y);
    fe_sq(&e, &xpy);
    fe_sub(&e, &e, &a);
    fe_sub(&e, &e, &b);
    fe_add(&g, &d, &b);
    fe_sub(&f, &g, &c);
    fe_sub(&h, &d, &b);

    fe_mul(&out->X, &e, &f);
    fe_mul(&out->Y, &g, &h);
    fe_mul(&out->T, &e, &h);
    fe_mul(&out->Z, &f, &g);
}

static void ge_cmov(ge25519_p3 *a, const ge25519_p3 *b, uint64_t cond) {
    fe_cmov(&a->X, &b->X, cond);
    fe_cmov(&a->Y, &b->Y, cond);
    fe_cmov(&a->Z, &b->Z, cond);
    fe_cmov(&a->T, &b->T, cond);
}

void r255_scalarmult(ge25519_p3 *out, const uint8_t scalar[32], const ge25519_p3 *p) {
    ge25519_p3 acc;
    acc.X = FE_ZERO;
    acc.Y = FE_ONE;
    acc.Z = FE_ONE;
    acc.T = FE_ZERO;

    ge25519_p3 base = *p;
    for (int i = 0; i < 256; i++) {
        uint64_t bit = (uint64_t)((scalar[i >> 3] >> (i & 7)) & 1u);
        ge25519_p3 sum;
        ge_add(&sum, &acc, &base);
        ge_cmov(&acc, &sum, bit);
        ge_dbl(&base, &base);
    }
    *out = acc;
}

void r255_scalarmult_base(ge25519_p3 *out, const uint8_t scalar[32]) {
    ge25519_p3 base;
    base.X = FE_BASE_X;
    base.Y = FE_BASE_Y;
    base.Z = FE_ONE;
    base.T = FE_BASE_T;
    r255_scalarmult(out, scalar, &base);
}

/* RFC 9496 Section 4.3.2 ENCODE */
void r255_encode(uint8_t out[32], const ge25519_p3 *p) {
    fe25519 u1, t1, t2, u2, inv_sqrt, den_inv, z_inv, x, y, den1, den2, ix, iy, magic, s;
    fe_add(&t1, &p->Z, &p->Y);
    fe_sub(&t2, &p->Z, &p->Y);
    fe_mul(&u1, &t1, &t2);
    fe_mul(&u2, &p->X, &p->Y);

    fe_sq(&t1, &u2);
    fe_mul(&t1, &u1, &t1);
    sqrt_ratio_m1(&inv_sqrt, &FE_ONE, &t1);

    fe_mul(&den1, &inv_sqrt, &u1);
    fe_mul(&den2, &inv_sqrt, &u2);
    fe_mul(&z_inv, &den1, &den2);
    fe_mul(&z_inv, &z_inv, &p->T);

    fe_mul(&ix, &p->X, &FE_SQRT_M1);
    fe_mul(&iy, &p->Y, &FE_SQRT_M1);
    fe_mul(&magic, &den1, &FE_INVSQRT_A_MINUS_D);

    fe_mul(&t1, &p->T, &z_inv);
    uint64_t rotate = fe_is_negative(&t1);

    x = p->X;
    y = p->Y;
    den_inv = den2;
    fe_cmov(&x, &iy, rotate);
    fe_cmov(&y, &ix, rotate);
    fe_cmov(&den_inv, &magic, rotate);

    fe_mul(&t1, &x, &z_inv);
    fe25519 y_neg;
    fe_neg(&y_neg, &y);
    fe_cmov(&y, &y_neg, fe_is_negative(&t1));

    fe_sub(&s, &p->Z, &y);
    fe_mul(&s, &den_inv, &s);
    fe_abs(&s, &s);
    fe_to_bytes(out, &s);
}

/* RFC 9496 Section 4.3.1 DECODE */
bool r255_decode(ge25519_p3 *out, const uint8_t in[32]) {
    fe25519 s;
    fe_from_bytes_masked(&s, in);
    uint8_t canon[32];
    fe_to_bytes(canon, &s);
    if (memcmp(canon, in, 32) != 0) return false;
    if (fe_is_negative(&s)) return false;

    fe25519 ss, u1, u2, u2_sq, v, inv_sqrt, den_x, den_y, x, y, t, z;
    fe_sq(&ss, &s);
    fe_sub(&u1, &FE_ONE, &ss);
    fe_add(&u2, &FE_ONE, &ss);
    fe_sq(&u2_sq, &u2);

    fe_sq(&t, &u1);
    fe_mul(&v, &FE_D, &t);
    fe_neg(&v, &v);
    fe_sub(&v, &v, &u2_sq);

    fe_mul(&t, &v, &u2_sq);
    uint64_t ok = sqrt_ratio_m1(&inv_sqrt, &FE_ONE, &t);
    if (!ok) return false;

    fe_mul(&den_x, &inv_sqrt, &u2);
    fe_mul(&den_y, &inv_sqrt, &den_x);
    fe_mul(&den_y, &den_y, &v);

    fe_add(&x, &s, &s);
    fe_mul(&x, &x, &den_x);
    fe_abs(&x, &x);

    fe_mul(&y, &u1, &den_y);
    z = FE_ONE;
    fe_mul(&t, &x, &y);

    if (fe_is_negative(&t) || fe_is_zero(&y)) return false;

    out->X = x;
    out->Y = y;
    out->Z = z;
    out->T = t;
    return true;
}

/* RFC 9496 Section 4.3.4 MAP */
static void r255_map(ge25519_p3 *out, const fe25519 *t_in) {
    fe25519 r, u, v, s, t, c, N, m1, r_plus_d, m1_minus_rd, one_p_r;
    fe_sq(&r, t_in);
    fe_mul(&r, &FE_SQRT_M1, &r);

    fe_add(&one_p_r, &r, &FE_ONE);
    fe_mul(&u, &one_p_r, &FE_ONE_MINUS_D_SQ);

    fe_neg(&m1, &FE_ONE);
    fe_mul(&t, &r, &FE_D);
    fe_sub(&m1_minus_rd, &m1, &t);
    fe_add(&r_plus_d, &r, &FE_D);
    fe_mul(&v, &m1_minus_rd, &r_plus_d);

    uint64_t was_square = sqrt_ratio_m1(&s, &u, &v);

    fe_mul(&t, &s, t_in);
    fe_abs(&t, &t);
    fe_neg(&t, &t);
    fe_cmov(&s, &t, 1ULL - was_square);

    c = m1;
    fe_cmov(&c, &r, 1ULL - was_square);

    fe_sub(&t, &r, &FE_ONE);
    fe_mul(&t, &c, &t);
    fe_mul(&t, &t, &FE_D_MINUS_ONE_SQ);
    fe_sub(&N, &t, &v);

    fe25519 w0, w1, s_sq, w2, w3;
    fe_add(&w0, &s, &s);
    fe_mul(&w0, &w0, &v);
    fe_mul(&w1, &N, &FE_SQRT_AD_MINUS_ONE);
    fe_sq(&s_sq, &s);
    fe_sub(&w2, &FE_ONE, &s_sq);
    fe_add(&w3, &FE_ONE, &s_sq);

    fe_mul(&out->X, &w0, &w3);
    fe_mul(&out->Y, &w2, &w1);
    fe_mul(&out->Z, &w1, &w3);
    fe_mul(&out->T, &w0, &w2);
}

void r255_from_uniform(ge25519_p3 *out, const uint8_t r64[64]) {
    fe25519 t0, t1;
    fe_from_bytes_masked(&t0, r64);
    fe_from_bytes_masked(&t1, r64 + 32);
    ge25519_p3 p0, p1;
    r255_map(&p0, &t0);
    r255_map(&p1, &t1);
    ge_add(out, &p0, &p1);
}

void r255_hash_to_group(ge25519_p3 *out, const uint8_t *msg, uint32_t msg_len, const uint8_t *dst, uint32_t dst_len) {
    /* RFC 9380 expand_message_xmd(SHA-512, 64) */
    uint8_t b0[64], b1[64];
    crypto_sha512_ctx ctx;
    uint8_t z_pad[128];
    memset(z_pad, 0, sizeof(z_pad));

    uint8_t l_i_b0[3] = { 0, 64, 0 };
    uint8_t dst_prime_len = (uint8_t)dst_len;

    crypto_sha512_init(&ctx);
    crypto_sha512_update(&ctx, z_pad, 128);
    crypto_sha512_update(&ctx, msg, msg_len);
    crypto_sha512_update(&ctx, l_i_b0, 3);
    crypto_sha512_update(&ctx, dst, dst_len);
    crypto_sha512_update(&ctx, &dst_prime_len, 1);
    crypto_sha512_final(&ctx, b0);

    uint8_t one = 1;
    crypto_sha512_init(&ctx);
    crypto_sha512_update(&ctx, b0, 64);
    crypto_sha512_update(&ctx, &one, 1);
    crypto_sha512_update(&ctx, dst, dst_len);
    crypto_sha512_update(&ctx, &dst_prime_len, 1);
    crypto_sha512_final(&ctx, b1);

    r255_from_uniform(out, b1);
}

void r255_scalar_reduce64(uint8_t out[32], const uint8_t in[64]) {
    crypto_eddsa_reduce(out, in);
}

void r255_scalar_mul(uint8_t out[32], const uint8_t a[32], const uint8_t b[32]) {
    uint8_t zero[32];
    memset(zero, 0, 32);
    crypto_eddsa_mul_add(out, a, b, zero);
}

/* Computes out = scalar^(-1) mod l = scalar^(l - 2) mod l */
void r255_scalar_invert(uint8_t out[32], const uint8_t scalar[32]) {
    /* l - 2 in little-endian bytes:
       l = 0x1000000000000000000000000000000014def9dea2f79cd65812631a5cf5d3ed
       l - 2 = ...cf5d3eb */
    static const uint8_t L_MINUS_2[32] = {
        0xeb,0xd3,0xf5,0x5c,0x1a,0x63,0x12,0x58,
        0xd6,0x9c,0xf7,0xa2,0xde,0xf9,0xde,0x14,
        0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x00,
        0x00,0x00,0x00,0x00,0x00,0x00,0x00,0x10
    };
    uint8_t res[32];
    memset(res, 0, 32);
    res[0] = 1;
    uint8_t base[32];
    memcpy(base, scalar, 32);
    for (int i = 0; i < 253; i++) {
        if ((L_MINUS_2[i >> 3] >> (i & 7)) & 1u) {
            uint8_t tmp[32];
            r255_scalar_mul(tmp, res, base);
            memcpy(res, tmp, 32);
        }
        uint8_t sq[32];
        r255_scalar_mul(sq, base, base);
        memcpy(base, sq, 32);
    }
    memcpy(out, res, 32);
}
