#include "ed25519_ops.h"
#include <string.h>

typedef __uint128_t u128;

static const uint64_t MASK51 = (1ULL << 51) - 1ULL;

/* d = -121665 / 121666 mod (2^255 - 19) */
static const fe25519 FE_D = {{
    0x34dca135978a3ULL, 0x1a8283b156ebdULL, 0x5e7a26001c029ULL,
    0x739c663a03cbbULL, 0x52036cee2b6ffULL
}};

/* 2 * d mod p */
static const fe25519 FE_2D = {{
    0x69b9426b2f159ULL, 0x35050762add7aULL, 0x3cf44c0038052ULL,
    0x6738cc7407977ULL, 0x2406d9dc56dffULL
}};

/* sqrt(-1) mod p */
static const fe25519 FE_SQRT_M1 = {{
    0x61b274a0ea0b0ULL, 0x0d5a5fc8f189dULL, 0x7ef5e9cbd0c60ULL,
    0x78595a6804c9eULL, 0x2b8324804fc1dULL
}};

static void fe_zero(fe25519 *h) {
    memset(h, 0, sizeof(*h));
}

static void fe_one(fe25519 *h) {
    fe_zero(h);
    h->v[0] = 1ULL;
}

static void fe_copy(fe25519 *h, const fe25519 *f) {
    *h = *f;
}

static void fe_carry(fe25519 *h) {
    uint64_t c;
    for (int i = 0; i < 4; i++) {
        c = h->v[i] >> 51;
        h->v[i] &= MASK51;
        h->v[i + 1] += c;
    }
    c = h->v[4] >> 51;
    h->v[4] &= MASK51;
    h->v[0] += c * 19ULL;
    c = h->v[0] >> 51;
    h->v[0] &= MASK51;
    h->v[1] += c;
}

static void fe_reduce_full(fe25519 *h) {
    fe_carry(h);
    fe_carry(h);
    uint64_t q = (h->v[0] + 19ULL) >> 51;
    q = (h->v[1] + q) >> 51;
    q = (h->v[2] + q) >> 51;
    q = (h->v[3] + q) >> 51;
    q = (h->v[4] + q) >> 51;

    h->v[0] += 19ULL * q;
    for (int i = 0; i < 4; i++) {
        uint64_t c = h->v[i] >> 51;
        h->v[i] &= MASK51;
        h->v[i + 1] += c;
    }
    h->v[4] &= MASK51;
}

static void fe_add(fe25519 *h, const fe25519 *f, const fe25519 *g) {
    for (int i = 0; i < 5; i++) {
        h->v[i] = f->v[i] + g->v[i];
    }
    fe_carry(h);
}

static void fe_sub(fe25519 *h, const fe25519 *f, const fe25519 *g) {
    /* 2 * p in 51-bit limbs */
    static const uint64_t TWO_P[5] = {
        0xfffffffffffdaULL, 0xffffffffffffeULL, 0xffffffffffffeULL,
        0xffffffffffffeULL, 0xffffffffffffeULL
    };
    for (int i = 0; i < 5; i++) {
        h->v[i] = (f->v[i] + TWO_P[i]) - g->v[i];
    }
    fe_carry(h);
}

static void fe_neg(fe25519 *h, const fe25519 *f) {
    fe25519 z;
    fe_zero(&z);
    fe_sub(h, &z, f);
}

static inline u128 mul64_128(uint64_t a, uint64_t b) {
    uint64_t a0 = (uint32_t)a;
    uint64_t a1 = a >> 32;
    uint64_t b0 = (uint32_t)b;
    uint64_t b1 = b >> 32;
    uint64_t lo = a0 * b0;
    uint64_t mid1 = a0 * b1;
    uint64_t mid2 = a1 * b0;
    uint64_t hi = a1 * b1;
    u128 res = (u128)lo + (((u128)mid1 + (u128)mid2) << 32) + ((u128)hi << 64);
    return res;
}

static void fe_mul(fe25519 *h, const fe25519 *f, const fe25519 *g) {
    uint64_t f0 = f->v[0], f1 = f->v[1], f2 = f->v[2], f3 = f->v[3], f4 = f->v[4];
    uint64_t g0 = g->v[0], g1 = g->v[1], g2 = g->v[2], g3 = g->v[3], g4 = g->v[4];
    uint64_t g1_19 = g1 * 19ULL, g2_19 = g2 * 19ULL, g3_19 = g3 * 19ULL, g4_19 = g4 * 19ULL;

    u128 t0 = mul64_128(f0, g0) + mul64_128(f1, g4_19) + mul64_128(f2, g3_19) + mul64_128(f3, g2_19) + mul64_128(f4, g1_19);
    u128 t1 = mul64_128(f0, g1) + mul64_128(f1, g0)    + mul64_128(f2, g4_19) + mul64_128(f3, g3_19) + mul64_128(f4, g2_19);
    u128 t2 = mul64_128(f0, g2) + mul64_128(f1, g1)    + mul64_128(f2, g0)    + mul64_128(f3, g4_19) + mul64_128(f4, g3_19);
    u128 t3 = mul64_128(f0, g3) + mul64_128(f1, g2)    + mul64_128(f2, g1)    + mul64_128(f3, g0)    + mul64_128(f4, g4_19);
    u128 t4 = mul64_128(f0, g4) + mul64_128(f1, g3)    + mul64_128(f2, g2)    + mul64_128(f3, g1)    + mul64_128(f4, g0);

    u128 c;
    c = t0 >> 51; h->v[0] = (uint64_t)t0 & MASK51; t1 += c;
    c = t1 >> 51; h->v[1] = (uint64_t)t1 & MASK51; t2 += c;
    c = t2 >> 51; h->v[2] = (uint64_t)t2 & MASK51; t3 += c;
    c = t3 >> 51; h->v[3] = (uint64_t)t3 & MASK51; t4 += c;
    c = t4 >> 51; h->v[4] = (uint64_t)t4 & MASK51;
    h->v[0] += (uint64_t)c * 19ULL;
    fe_carry(h);
}

static void fe_sq(fe25519 *h, const fe25519 *f) {
    fe_mul(h, f, f);
}

static void fe_frombytes(fe25519 *h, const uint8_t s[32]) {
    uint64_t w[4];
    for (int i = 0; i < 4; i++) {
        w[i] = ((uint64_t)s[i * 8 + 0]) |
               ((uint64_t)s[i * 8 + 1] << 8) |
               ((uint64_t)s[i * 8 + 2] << 16) |
               ((uint64_t)s[i * 8 + 3] << 24) |
               ((uint64_t)s[i * 8 + 4] << 32) |
               ((uint64_t)s[i * 8 + 5] << 40) |
               ((uint64_t)s[i * 8 + 6] << 48) |
               ((uint64_t)s[i * 8 + 7] << 56);
    }
    w[3] &= (1ULL << 63) - 1ULL;
    h->v[0] = w[0] & MASK51;
    h->v[1] = ((w[0] >> 51) | (w[1] << 13)) & MASK51;
    h->v[2] = ((w[1] >> 38) | (w[2] << 26)) & MASK51;
    h->v[3] = ((w[2] >> 25) | (w[3] << 39)) & MASK51;
    h->v[4] = (w[3] >> 12) & MASK51;
}

static void fe_tobytes(uint8_t s[32], const fe25519 *f) {
    fe25519 t = *f;
    fe_reduce_full(&t);
    uint64_t w0 = t.v[0] | (t.v[1] << 51);
    uint64_t w1 = (t.v[1] >> 13) | (t.v[2] << 38);
    uint64_t w2 = (t.v[2] >> 26) | (t.v[3] << 25);
    uint64_t w3 = (t.v[3] >> 39) | (t.v[4] << 12);
    uint64_t w[4] = { w0, w1, w2, w3 };
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 8; j++) {
            s[i * 8 + j] = (uint8_t)(w[i] >> (j * 8));
        }
    }
}

static int fe_iszero(const fe25519 *f) {
    uint8_t b[32];
    fe_tobytes(b, f);
    uint8_t acc = 0;
    for (int i = 0; i < 32; i++) acc |= b[i];
    return acc == 0;
}

static int fe_eq(const fe25519 *a, const fe25519 *b) {
    fe25519 diff;
    fe_sub(&diff, a, b);
    return fe_iszero(&diff);
}

static int fe_isnegative(const fe25519 *f) {
    uint8_t b[32];
    fe_tobytes(b, f);
    return (b[0] & 1) != 0;
}

static void fe_invert(fe25519 *out, const fe25519 *z) {
    fe25519 t0, t1, t2, t3;
    fe_sq(&t0, z);
    fe_sq(&t1, &t0);
    fe_sq(&t1, &t1);
    fe_mul(&t1, z, &t1);
    fe_mul(&t0, &t0, &t1);
    fe_sq(&t2, &t0);
    fe_mul(&t1, &t1, &t2);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 5; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 10; i++) fe_sq(&t2, &t2);
    fe_mul(&t2, &t2, &t1);
    fe_sq(&t3, &t2);
    for (int i = 1; i < 20; i++) fe_sq(&t3, &t3);
    fe_mul(&t2, &t3, &t2);
    fe_sq(&t2, &t2);
    for (int i = 1; i < 10; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t2, &t1);
    for (int i = 1; i < 50; i++) fe_sq(&t2, &t2);
    fe_mul(&t2, &t2, &t1);
    fe_sq(&t3, &t2);
    for (int i = 1; i < 100; i++) fe_sq(&t3, &t3);
    fe_mul(&t2, &t3, &t2);
    fe_sq(&t2, &t2);
    for (int i = 1; i < 50; i++) fe_sq(&t2, &t2);
    fe_mul(&t1, &t2, &t1);
    fe_sq(&t1, &t1);
    for (int i = 1; i < 5; i++) fe_sq(&t1, &t1);
    fe_mul(out, &t1, &t0);
}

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

void ge25519_zero(ge25519_p3 *r) {
    fe_zero(&r->X);
    fe_one(&r->Y);
    fe_one(&r->Z);
    fe_zero(&r->T);
}

void ge25519_neg(ge25519_p3 *r, const ge25519_p3 *p) {
    fe_neg(&r->X, &p->X);
    fe_copy(&r->Y, &p->Y);
    fe_copy(&r->Z, &p->Z);
    fe_neg(&r->T, &p->T);
}

void ge25519_add(ge25519_p3 *r, const ge25519_p3 *p, const ge25519_p3 *q) {
    fe25519 ypx1, ymx1, ypx2, ymx2;
    fe25519 A, B, C, D, E, F, G, H;

    fe_sub(&ymx1, &p->Y, &p->X);
    fe_add(&ypx1, &p->Y, &p->X);
    fe_sub(&ymx2, &q->Y, &q->X);
    fe_add(&ypx2, &q->Y, &q->X);

    fe_mul(&A, &ymx1, &ymx2);
    fe_mul(&B, &ypx1, &ypx2);
    fe_mul(&C, &p->T, &q->T);
    fe_mul(&C, &C, &FE_2D);
    fe_mul(&D, &p->Z, &q->Z);
    fe_add(&D, &D, &D);

    fe_sub(&E, &B, &A);
    fe_sub(&F, &D, &C);
    fe_add(&G, &D, &C);
    fe_add(&H, &B, &A);

    fe_mul(&r->X, &E, &F);
    fe_mul(&r->Y, &G, &H);
    fe_mul(&r->T, &E, &H);
    fe_mul(&r->Z, &F, &G);
}

void ge25519_dbl(ge25519_p3 *r, const ge25519_p3 *p) {
    fe25519 A, B, C, D, E, F, G, H, xy;
    fe_sq(&A, &p->X);
    fe_sq(&B, &p->Y);
    fe_sq(&C, &p->Z);
    fe_add(&C, &C, &C);
    fe_neg(&D, &A);

    fe_add(&xy, &p->X, &p->Y);
    fe_sq(&E, &xy);
    fe_sub(&E, &E, &A);
    fe_sub(&E, &E, &B);

    fe_add(&G, &D, &B);
    fe_sub(&F, &G, &C);
    fe_sub(&H, &D, &B);

    fe_mul(&r->X, &E, &F);
    fe_mul(&r->Y, &G, &H);
    fe_mul(&r->T, &E, &H);
    fe_mul(&r->Z, &F, &G);
}

static void ge_cmov(ge25519_p3 *t, const ge25519_p3 *u, uint64_t b) {
    uint64_t mask = 0ULL - (b & 1ULL);
    for (int i = 0; i < 5; i++) {
        t->X.v[i] ^= mask & (t->X.v[i] ^ u->X.v[i]);
        t->Y.v[i] ^= mask & (t->Y.v[i] ^ u->Y.v[i]);
        t->Z.v[i] ^= mask & (t->Z.v[i] ^ u->Z.v[i]);
        t->T.v[i] ^= mask & (t->T.v[i] ^ u->T.v[i]);
    }
}

void ge25519_scalarmult(ge25519_p3 *r, const uint8_t s[32], const ge25519_p3 *p) {
    ge25519_p3 acc, tmp;
    ge25519_zero(&acc);
    for (int byte_idx = 31; byte_idx >= 0; byte_idx--) {
        for (int bit = 7; bit >= 0; bit--) {
            ge25519_dbl(&acc, &acc);
            ge25519_add(&tmp, &acc, p);
            ge_cmov(&acc, &tmp, (s[byte_idx] >> bit) & 1U);
        }
    }
    *r = acc;
}

void ge25519_mul_cofactor8(ge25519_p3 *r, const ge25519_p3 *p) {
    ge25519_p3 t;
    ge25519_dbl(&t, p);
    ge25519_dbl(&t, &t);
    ge25519_dbl(r, &t);
}

int ge25519_frombytes(ge25519_p3 *r, const uint8_t s[32]) {
    fe25519 y, y2, u, v, v3, v7, uv7, x, check, neg_x;
    uint8_t canonical[32];

    fe_frombytes(&y, s);
    /* Reject non-canonical y >= p */
    fe_tobytes(canonical, &y);
    uint8_t s_masked[32];
    memcpy(s_masked, s, 32);
    s_masked[31] &= 0x7f;
    if (memcmp(canonical, s_masked, 32) != 0) {
        return -1;
    }

    fe_one(&r->Z);
    fe_copy(&r->Y, &y);
    fe_sq(&y2, &y);
    fe_sub(&u, &y2, &r->Z);          /* u = y^2 - 1 */
    fe_mul(&v, &y2, &FE_D);
    fe_add(&v, &v, &r->Z);           /* v = d*y^2 + 1 */

    fe_sq(&v3, &v);
    fe_mul(&v3, &v3, &v);            /* v^3 */
    fe_sq(&v7, &v3);
    fe_mul(&v7, &v7, &v);            /* v^7 */

    fe_mul(&uv7, &u, &v7);
    fe_pow22523(&x, &uv7);
    fe_mul(&x, &x, &u);
    fe_mul(&x, &x, &v3);             /* x = u*v^3*(u*v^7)^((p-5)/8) */

    fe_sq(&check, &x);
    fe_mul(&check, &check, &v);      /* v * x^2 */
    if (!fe_eq(&check, &u)) {
        fe_mul(&x, &x, &FE_SQRT_M1);
        fe_sq(&check, &x);
        fe_mul(&check, &check, &v);
        if (!fe_eq(&check, &u)) {
            return -1;
        }
    }

    int sign = (s[31] >> 7) & 1;
    if (fe_iszero(&x) && sign) {
        return -1;
    }
    if (fe_isnegative(&x) != sign) {
        fe_neg(&neg_x, &x);
        fe_copy(&x, &neg_x);
    }

    fe_copy(&r->X, &x);
    fe_mul(&r->T, &r->X, &r->Y);
    return 0;
}

void ge25519_tobytes(uint8_t s[32], const ge25519_p3 *p) {
    fe25519 recip, x, y;
    fe_invert(&recip, &p->Z);
    fe_mul(&x, &p->X, &recip);
    fe_mul(&y, &p->Y, &recip);
    fe_tobytes(s, &y);
    s[31] ^= (uint8_t)(fe_isnegative(&x) << 7);
}

int ge25519_is_identity(const ge25519_p3 *p) {
    return fe_iszero(&p->X) && fe_eq(&p->Y, &p->Z);
}

int ge25519_is_on_curve(const ge25519_p3 *p) {
    if (fe_iszero(&p->Z)) return 0;
    fe25519 z2, z4, x2, y2, lhs, rhs, dx2y2, tcheck;
    fe_sq(&x2, &p->X);
    fe_sq(&y2, &p->Y);
    fe_sq(&z2, &p->Z);
    fe_sq(&z4, &z2);
    /* -X^2*Z^2 + Y^2*Z^2 == Z^4 + d * X^2 * Y^2 */
    fe_sub(&lhs, &y2, &x2);
    fe_mul(&lhs, &lhs, &z2);
    fe_mul(&dx2y2, &x2, &y2);
    fe_mul(&dx2y2, &dx2y2, &FE_D);
    fe_add(&rhs, &z4, &dx2y2);
    /* Also verify X * Y == T * Z */
    fe25519 xy, tz;
    fe_mul(&xy, &p->X, &p->Y);
    fe_mul(&tz, &p->T, &p->Z);
    fe_sub(&tcheck, &xy, &tz);
    return fe_eq(&lhs, &rhs) && fe_iszero(&tcheck);
}
