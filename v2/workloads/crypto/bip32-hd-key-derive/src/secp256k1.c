#include "secp256k1.h"

// p = 2^256 - 2^32 - 977
static const u256_t SECP_P = {{
    0xFFFFFFFEFFFFFC2FULL, 0xFFFFFFFFFFFFFFFFULL,
    0xFFFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFFFULL
}};

// n = group order
static const u256_t SECP_N = {{
    0xBFD25E8CD0364141ULL, 0xBAAEDCE6AF48A03BULL,
    0xFFFFFFFFFFFFFFFEULL, 0xFFFFFFFFFFFFFFFFULL
}};

static const u256_t SECP_GX = {{
    0x59F2815B16F81798ULL, 0x029BFCDB2DCE28D9ULL,
    0x55A06295CE870B07ULL, 0x79BE667EF9DCBBACULL
}};

static const u256_t SECP_GY = {{
    0x9C47D08FFB10D4B8ULL, 0xFD17B448A6855419ULL,
    0x5DA4FBFC0E1108A8ULL, 0x483ADA7726A3C465ULL
}};

static const uint64_t P_RED = 0x1000003D1ULL; // 2^32 + 977

void u256_from_be(u256_t *out, const uint8_t be[32]) {
    for (int i = 0; i < 4; i++) {
        const uint8_t *p = be + (3 - i) * 8;
        out->d[i] = ((uint64_t)p[0] << 56) | ((uint64_t)p[1] << 48) |
                    ((uint64_t)p[2] << 40) | ((uint64_t)p[3] << 32) |
                    ((uint64_t)p[4] << 24) | ((uint64_t)p[5] << 16) |
                    ((uint64_t)p[6] << 8)  | (uint64_t)p[7];
    }
}

void u256_to_be(uint8_t be[32], const u256_t *a) {
    for (int i = 0; i < 4; i++) {
        uint8_t *p = be + (3 - i) * 8;
        uint64_t v = a->d[i];
        p[0] = (uint8_t)(v >> 56);
        p[1] = (uint8_t)(v >> 48);
        p[2] = (uint8_t)(v >> 40);
        p[3] = (uint8_t)(v >> 32);
        p[4] = (uint8_t)(v >> 24);
        p[5] = (uint8_t)(v >> 16);
        p[6] = (uint8_t)(v >> 8);
        p[7] = (uint8_t)v;
    }
}

static int u256_cmp(const u256_t *a, const u256_t *b) {
    for (int i = 3; i >= 0; i--) {
        if (a->d[i] < b->d[i]) return -1;
        if (a->d[i] > b->d[i]) return 1;
    }
    return 0;
}

static int u256_is_zero(const u256_t *a) {
    return (a->d[0] | a->d[1] | a->d[2] | a->d[3]) == 0;
}

static uint64_t u256_add_raw(u256_t *r, const u256_t *a, const u256_t *b) {
    unsigned __int128 c = 0;
    for (int i = 0; i < 4; i++) {
        c += (unsigned __int128)a->d[i] + b->d[i];
        r->d[i] = (uint64_t)c;
        c >>= 64;
    }
    return (uint64_t)c;
}

static uint64_t u256_sub_raw(u256_t *r, const u256_t *a, const u256_t *b) {
    unsigned __int128 borrow = 0;
    for (int i = 0; i < 4; i++) {
        unsigned __int128 av = a->d[i];
        unsigned __int128 bv = (unsigned __int128)b->d[i] + borrow;
        if (av < bv) {
            r->d[i] = (uint64_t)((((unsigned __int128)1 << 64) + av) - bv);
            borrow = 1;
        } else {
            r->d[i] = (uint64_t)(av - bv);
            borrow = 0;
        }
    }
    return (uint64_t)borrow;
}

static void fe_norm(u256_t *a) {
    if (u256_cmp(a, &SECP_P) >= 0) {
        u256_sub_raw(a, a, &SECP_P);
    }
}

static void fe_add(u256_t *r, const u256_t *a, const u256_t *b) {
    uint64_t c = u256_add_raw(r, a, b);
    if (c || u256_cmp(r, &SECP_P) >= 0) {
        u256_sub_raw(r, r, &SECP_P);
    }
}

static void fe_sub(u256_t *r, const u256_t *a, const u256_t *b) {
    uint64_t borrow = u256_sub_raw(r, a, b);
    if (borrow) {
        u256_add_raw(r, r, &SECP_P);
    }
}

static inline void mul64_128(uint64_t a, uint64_t b, uint64_t *lo, uint64_t *hi) {
    uint64_t a0 = (uint32_t)a, a1 = a >> 32;
    uint64_t b0 = (uint32_t)b, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
    *lo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
    *hi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

static void fe_mul(u256_t *r, const u256_t *a, const u256_t *b) {
    uint64_t t[8] = {0};
    for (int i = 0; i < 4; i++) {
        uint64_t carry = 0;
        for (int j = 0; j < 4; j++) {
            uint64_t plo, phi;
            mul64_128(a->d[i], b->d[j], &plo, &phi);
            unsigned __int128 sum = (unsigned __int128)plo + t[i + j] + carry;
            t[i + j] = (uint64_t)sum;
            carry = phi + (uint64_t)(sum >> 64);
        }
        t[i + 4] += carry;
    }

    // Reduce t[0..7] mod (2^256 - P_RED)
    unsigned __int128 acc = 0;
    uint64_t u[5];
    for (int i = 0; i < 4; i++) {
        uint64_t plo, phi;
        mul64_128(t[i + 4], P_RED, &plo, &phi);
        acc += (unsigned __int128)t[i] + plo;
        u[i] = (uint64_t)acc;
        acc = phi + (acc >> 64);
    }
    u[4] = (uint64_t)acc;

    // Second fold: u[4] * P_RED added to u[0..3]
    uint64_t flo, fhi;
    mul64_128(u[4], P_RED, &flo, &fhi);
    unsigned __int128 c2 = (unsigned __int128)u[0] + flo;
    r->d[0] = (uint64_t)c2;
    c2 = fhi + (c2 >> 64);
    for (int i = 1; i < 4; i++) {
        c2 += u[i];
        r->d[i] = (uint64_t)c2;
        c2 >>= 64;
    }
    if (c2) {
        // Remaining 1-bit carry adds P_RED
        unsigned __int128 c3 = (unsigned __int128)r->d[0] + P_RED;
        r->d[0] = (uint64_t)c3;
        c3 >>= 64;
        for (int i = 1; i < 4; i++) {
            c3 += r->d[i];
            r->d[i] = (uint64_t)c3;
            c3 >>= 64;
        }
    }
    fe_norm(r);
}

static void fe_sqr(u256_t *r, const u256_t *a) {
    fe_mul(r, a, a);
}

static void fe_pow(u256_t *r, const u256_t *a, const u256_t *exp) {
    u256_t res = {{1, 0, 0, 0}};
    u256_t base = *a;
    for (int i = 0; i < 4; i++) {
        uint64_t w = exp->d[i];
        for (int b = 0; b < 64; b++) {
            if (w & 1ULL) fe_mul(&res, &res, &base);
            fe_sqr(&base, &base);
            w >>= 1;
        }
    }
    *r = res;
}

static void fe_inv(u256_t *r, const u256_t *a) {
    // p - 2
    static const u256_t PM2 = {{
        0xFFFFFFFEFFFFFC2DULL, 0xFFFFFFFFFFFFFFFFULL,
        0xFFFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFFFULL
    }};
    fe_pow(r, a, &PM2);
}

static int fe_sqrt(u256_t *r, const u256_t *a) {
    // (p + 1) / 4 = 0x3FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFBFFFFF0C
    static const u256_t PP1_4 = {{
        0xFFFFFFFFBFFFFF0CULL, 0xFFFFFFFFFFFFFFFFULL,
        0xFFFFFFFFFFFFFFFFULL, 0x3FFFFFFFFFFFFFFFULL
    }};
    u256_t cand, chk;
    fe_pow(&cand, a, &PP1_4);
    fe_sqr(&chk, &cand);
    if (u256_cmp(&chk, a) != 0) return 0;
    *r = cand;
    return 1;
}

int secp_scalar_is_valid(const u256_t *s) {
    return !u256_is_zero(s) && u256_cmp(s, &SECP_N) < 0;
}

secp_status_t secp_scalar_add_mod_n(u256_t *out, const u256_t *a, const u256_t *b) {
    if (u256_cmp(a, &SECP_N) >= 0) {
        return (secp_status_t){ 0u, 0xE1u };
    }
    uint64_t c = u256_add_raw(out, a, b);
    if (c || u256_cmp(out, &SECP_N) >= 0) {
        u256_sub_raw(out, out, &SECP_N);
    }
    if (u256_is_zero(out)) {
        return (secp_status_t){ 0u, 0xE2u };
    }
    return (secp_status_t){ 1u, (uint32_t)(out->d[0] ^ out->d[3]) };
}

static void secp_point_double(secp_point_t *r, const secp_point_t *p) {
    if (p->infinity || u256_is_zero(&p->y)) {
        r->infinity = 1;
        return;
    }
    // Jacobian doubling for a = 0:
    // S = 4*X*Y^2, M = 3*X^2
    // X' = M^2 - 2*S, Y' = M*(S - X') - 8*Y^4, Z' = 2*Y*Z
    u256_t xx, yy, yyyy, s, m, t, x3, y3, z3;
    fe_sqr(&xx, &p->x);
    fe_sqr(&yy, &p->y);
    fe_sqr(&yyyy, &yy);

    fe_mul(&s, &p->x, &yy);
    fe_add(&s, &s, &s);
    fe_add(&s, &s, &s); // 4*X*Y^2

    fe_add(&m, &xx, &xx);
    fe_add(&m, &m, &xx); // 3*X^2

    fe_sqr(&x3, &m);
    fe_sub(&x3, &x3, &s);
    fe_sub(&x3, &x3, &s);

    fe_sub(&t, &s, &x3);
    fe_mul(&y3, &m, &t);
    fe_add(&t, &yyyy, &yyyy);
    fe_add(&t, &t, &t);
    fe_add(&t, &t, &t); // 8*Y^4
    fe_sub(&y3, &y3, &t);

    fe_mul(&z3, &p->y, &p->z);
    fe_add(&z3, &z3, &z3);

    r->x = x3; r->y = y3; r->z = z3; r->infinity = 0;
}

void secp_point_add(secp_point_t *r, const secp_point_t *p, const secp_point_t *q) {
    if (p->infinity) { *r = *q; return; }
    if (q->infinity) { *r = *p; return; }

    u256_t z1z1, z2z2, u1, u2, s1, s2, h, i, j, r_val, v, t, x3, y3, z3;
    fe_sqr(&z1z1, &p->z);
    fe_sqr(&z2z2, &q->z);
    fe_mul(&u1, &p->x, &z2z2);
    fe_mul(&u2, &q->x, &z1z1);

    fe_mul(&t, &q->z, &z2z2);
    fe_mul(&s1, &p->y, &t);
    fe_mul(&t, &p->z, &z1z1);
    fe_mul(&s2, &q->y, &t);

    if (u256_cmp(&u1, &u2) == 0) {
        if (u256_cmp(&s1, &s2) == 0) {
            secp_point_double(r, p);
        } else {
            r->infinity = 1;
        }
        return;
    }

    fe_sub(&h, &u2, &u1);
    fe_add(&i, &h, &h);
    fe_sqr(&i, &i); // (2*H)^2
    fe_mul(&j, &h, &i);
    fe_sub(&r_val, &s2, &s1);
    fe_add(&r_val, &r_val, &r_val); // 2*(S2-S1)
    fe_mul(&v, &u1, &i);

    fe_sqr(&x3, &r_val);
    fe_sub(&x3, &x3, &j);
    fe_sub(&x3, &x3, &v);
    fe_sub(&x3, &x3, &v);

    fe_sub(&t, &v, &x3);
    fe_mul(&y3, &r_val, &t);
    fe_mul(&t, &s1, &j);
    fe_add(&t, &t, &t);
    fe_sub(&y3, &y3, &t);

    fe_add(&t, &p->z, &q->z);
    fe_sqr(&t, &t);
    fe_sub(&t, &t, &z1z1);
    fe_sub(&t, &t, &z2z2);
    fe_mul(&z3, &t, &h);

    r->x = x3; r->y = y3; r->z = z3; r->infinity = 0;
}

void secp_point_mul_base(secp_point_t *r, const u256_t *k) {
    secp_point_t acc;
    acc.infinity = 1;
    secp_point_t base;
    base.x = SECP_GX;
    base.y = SECP_GY;
    base.z = (u256_t){{1, 0, 0, 0}};
    base.infinity = 0;

    for (int i = 0; i < 4; i++) {
        uint64_t w = k->d[i];
        for (int b = 0; b < 64; b++) {
            if (w & 1ULL) {
                secp_point_add(&acc, &acc, &base);
            }
            secp_point_double(&base, &base);
            w >>= 1;
        }
    }
    *r = acc;
}

secp_status_t secp_point_to_compressed(uint8_t out[33], const secp_point_t *p) {
    if (p->infinity) {
        return (secp_status_t){ 0u, 0xE3u };
    }
    u256_t zinv, zinv2, zinv3, ax, ay;
    fe_inv(&zinv, &p->z);
    fe_sqr(&zinv2, &zinv);
    fe_mul(&zinv3, &zinv2, &zinv);
    fe_mul(&ax, &p->x, &zinv2);
    fe_mul(&ay, &p->y, &zinv3);
    out[0] = (ay.d[0] & 1ULL) ? 0x03 : 0x02;
    u256_to_be(out + 1, &ax);
    return (secp_status_t){ 1u, (uint32_t)(ax.d[0] ^ ay.d[0]) };
}

secp_status_t secp_point_from_compressed(secp_point_t *p, const uint8_t in[33]) {
    if (in[0] != 0x02 && in[0] != 0x03) {
        return (secp_status_t){ 0u, 0xE4u };
    }
    u256_t x, x3, rhs, y;
    u256_from_be(&x, in + 1);
    if (u256_cmp(&x, &SECP_P) >= 0) {
        return (secp_status_t){ 0u, 0xE5u };
    }
    fe_sqr(&x3, &x);
    fe_mul(&x3, &x3, &x);
    u256_t seven = {{7, 0, 0, 0}};
    fe_add(&rhs, &x3, &seven);
    if (!fe_sqrt(&y, &rhs)) {
        return (secp_status_t){ 0u, 0xE6u };
    }
    if ((y.d[0] & 1ULL) != (uint64_t)(in[0] & 1)) {
        u256_sub_raw(&y, &SECP_P, &y);
    }
    p->x = x;
    p->y = y;
    p->z = (u256_t){{1, 0, 0, 0}};
    p->infinity = 0;
    return (secp_status_t){ 1u, (uint32_t)(x.d[0] ^ y.d[0]) };
}

int secp_verify_on_curve(const u256_t *x, const u256_t *y) {
    u256_t y2, x3, rhs;
    u256_t seven = {{7, 0, 0, 0}};
    fe_sqr(&y2, y);
    fe_sqr(&x3, x);
    fe_mul(&x3, &x3, x);
    fe_add(&rhs, &x3, &seven);
    return u256_cmp(&y2, &rhs) == 0;
}
