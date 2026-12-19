#include "gf448.h"

#define LIMB_MASK ((1ULL << 56) - 1ULL)

static const uint64_t P_LIMBS[8] = {
    0xFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFULL,
    0xFFFFFFFFFFFFFEULL, 0xFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFULL
};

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

void gf448_zero(gf448_t *r) {
    __builtin_memset(r, 0, sizeof(*r));
}

void gf448_one(gf448_t *r) {
    gf448_zero(r);
    r->l[0] = 1;
}

void gf448_copy(gf448_t *r, const gf448_t *a) {
    __builtin_memcpy(r, a, sizeof(*r));
}

static void gf448_fold_carry(gf448_t *r) {
    uint64_t carry = 0;
    for (int pass = 0; pass < 2; pass++) {
        for (int i = 0; i < 8; i++) {
            uint64_t v = r->l[i] + carry;
            r->l[i] = v & LIMB_MASK;
            carry = v >> 56;
        }
        // 2^448 == 2^224 + 1 (mod p)
        r->l[0] += carry;
        r->l[4] += carry;
        carry = 0;
    }
}

void gf448_canon(gf448_t *r) {
    gf448_fold_carry(r);
    uint64_t tmp[8];
    uint64_t borrow = 0;
    for (int i = 0; i < 8; i++) {
        uint64_t sub = P_LIMBS[i] + borrow;
        if (r->l[i] < sub) {
            tmp[i] = (r->l[i] + (1ULL << 56)) - sub;
            borrow = 1;
        } else {
            tmp[i] = r->l[i] - sub;
            borrow = 0;
        }
    }
    if (borrow == 0) {
        __builtin_memcpy(r->l, tmp, sizeof(tmp));
    }
}

void gf448_add(gf448_t *r, const gf448_t *a, const gf448_t *b) {
    uint64_t carry = 0;
    for (int i = 0; i < 8; i++) {
        uint64_t v = a->l[i] + b->l[i] + carry;
        r->l[i] = v & LIMB_MASK;
        carry = v >> 56;
    }
    r->l[0] += carry;
    r->l[4] += carry;
    gf448_canon(r);
}

void gf448_sub(gf448_t *r, const gf448_t *a, const gf448_t *b) {
    // Compute a + 4*p - b to keep limbs positive, then fold
    uint64_t tmp[8];
    for (int i = 0; i < 8; i++) {
        uint64_t av = a->l[i] + (P_LIMBS[i] << 2);
        tmp[i] = av - b->l[i];
    }
    uint64_t carry = 0;
    for (int i = 0; i < 8; i++) {
        uint64_t v = tmp[i] + carry;
        r->l[i] = v & LIMB_MASK;
        carry = v >> 56;
    }
    r->l[0] += carry;
    r->l[4] += carry;
    gf448_canon(r);
}

void gf448_neg(gf448_t *r, const gf448_t *a) {
    gf448_t z;
    gf448_zero(&z);
    gf448_sub(r, &z, a);
}

static void mul4x4(uint64_t out[9], const uint64_t x[4], const uint64_t y[4]) {
    unsigned __int128 acc = 0;
    for (int k = 0; k < 7; k++) {
        int i0 = k < 4 ? 0 : k - 3;
        int i1 = k < 4 ? k : 3;
        for (int i = i0; i <= i1; i++) {
            uint64_t lo, hi;
            mul64_128(x[i], y[k - i], &lo, &hi);
            acc += ((unsigned __int128)hi << 64) | lo;
        }
        out[k] = (uint64_t)(acc & LIMB_MASK);
        acc >>= 56;
    }
    out[7] = (uint64_t)(acc & LIMB_MASK);
    out[8] = (uint64_t)(acc >> 56);
}

void gf448_mul(gf448_t *r, const gf448_t *a, const gf448_t *b) {
    // Karatsuba split: a = a0 + phi*a1, b = b0 + phi*b1 (phi = 2^224)
    uint64_t s0[4], s1[4];
    for (int i = 0; i < 4; i++) {
        s0[i] = a->l[i] + a->l[i + 4];
        s1[i] = b->l[i] + b->l[i + 4];
    }

    uint64_t L[9], H[9], M[9];
    mul4x4(L, a->l, b->l);
    mul4x4(H, a->l + 4, b->l + 4);
    mul4x4(M, s0, s1);

    // C = M - L - H (exact non-negative integer < 2^449)
    uint64_t C[9];
    __int128 borrow = 0;
    for (int i = 0; i < 9; i++) {
        __int128 diff = (__int128)M[i] - (__int128)L[i] - (__int128)H[i] - borrow;
        if (diff < 0) {
            __int128 q = ((-diff) + (1LL << 56) - 1) >> 56;
            diff += q << 56;
            borrow = q;
        } else {
            borrow = 0;
        }
        C[i] = (uint64_t)diff;
    }

    // Goldilocks reduction: phi^2 == phi + 1, phi^3 == 2*phi + 1 (mod p)
    uint64_t acc_lo[4], acc_hi[4];
    for (int i = 0; i < 4; i++) {
        acc_lo[i] = L[i] + C[i + 4] + H[i] + H[i + 4];
        acc_hi[i] = L[i + 4] + C[i] + C[i + 4] + H[i] + (H[i + 4] << 1);
    }
    acc_lo[0] += C[8];
    acc_hi[0] += (C[8] << 1);

    // Propagate carries across 8 limbs and fold top carry
    uint64_t carry = 0;
    for (int i = 0; i < 4; i++) {
        uint64_t v = acc_lo[i] + carry;
        r->l[i] = v & LIMB_MASK;
        carry = v >> 56;
    }
    for (int i = 0; i < 4; i++) {
        uint64_t v = acc_hi[i] + carry;
        r->l[i + 4] = v & LIMB_MASK;
        carry = v >> 56;
    }
    r->l[0] += carry;
    r->l[4] += carry;
    gf448_canon(r);
}

void gf448_sqr(gf448_t *r, const gf448_t *a) {
    gf448_mul(r, a, a);
}

void gf448_mul_i32(gf448_t *r, const gf448_t *a, int32_t k) {
    // Sign-extend int32_t k explicitly and multiply
    int64_t sk = (int64_t)k;
    int neg = sk < 0;
    uint64_t ak = (uint64_t)(neg ? -sk : sk);
    gf448_t t;
    unsigned __int128 carry = 0;
    for (int i = 0; i < 8; i++) {
        uint64_t lo, hi;
        mul64_128(a->l[i], ak, &lo, &hi);
        unsigned __int128 sum = ((unsigned __int128)hi << 64) | lo;
        sum += carry;
        t.l[i] = (uint64_t)(sum & LIMB_MASK);
        carry = sum >> 56;
    }
    // carry <= 2^32, fold via 2^448 == 2^224 + 1
    t.l[0] += (uint64_t)carry;
    t.l[4] += (uint64_t)carry;
    gf448_canon(&t);
    if (neg) gf448_neg(r, &t);
    else gf448_copy(r, &t);
}

int gf448_eq(const gf448_t *a, const gf448_t *b) {
    gf448_t ca = *a, cb = *b;
    gf448_canon(&ca);
    gf448_canon(&cb);
    uint64_t diff = 0;
    for (int i = 0; i < 8; i++) diff |= ca.l[i] ^ cb.l[i];
    return diff == 0;
}

int gf448_is_zero(const gf448_t *a) {
    gf448_t ca = *a;
    gf448_canon(&ca);
    uint64_t orall = 0;
    for (int i = 0; i < 8; i++) orall |= ca.l[i];
    return orall == 0;
}

// Compute a^(2^n) by n squarings
static void gf448_sqr_n(gf448_t *r, const gf448_t *a, int n) {
    gf448_copy(r, a);
    for (int i = 0; i < n; i++) gf448_sqr(r, r);
}

void gf448_inv(gf448_t *r, const gf448_t *a) {
    // p - 2 = 2^448 - 2^224 - 3
    // Addition chain via windows or binary exp of (p - 2)
    static const uint64_t PM2[7] = {
        0xFFFFFFFFFFFFFFFDULL, 0xFFFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFFFULL,
        0xFFFFFFFEFFFFFFFFULL, 0xFFFFFFFFFFFFFFFFULL, 0xFFFFFFFFFFFFFFFFULL,
        0xFFFFFFFFFFFFFFFFULL
    };
    gf448_t res, base;
    gf448_one(&res);
    gf448_copy(&base, a);
    for (int w = 0; w < 7; w++) {
        uint64_t v = PM2[w];
        for (int b = 0; b < 64; b++) {
            if (v & 1ULL) gf448_mul(&res, &res, &base);
            gf448_sqr(&base, &base);
            v >>= 1;
        }
    }
    gf448_copy(r, &res);
}

int gf448_sqrt(gf448_t *r, const gf448_t *a) {
    // (p + 1) / 4 = 2^446 - 2^222 = 2^222 * (2^224 - 1)
    // First build x^(2^224 - 1) via efficient doubling chain
    gf448_t x2, x4, x8, x16, x32, x64, x112, x224, chk;
    gf448_sqr(&x2, a); gf448_mul(&x2, &x2, a);          // 2^2 - 1
    gf448_sqr_n(&x4, &x2, 2); gf448_mul(&x4, &x4, &x2); // 2^4 - 1
    gf448_sqr_n(&x8, &x4, 4); gf448_mul(&x8, &x8, &x4); // 2^8 - 1
    gf448_sqr_n(&x16, &x8, 8); gf448_mul(&x16, &x16, &x8); // 2^16 - 1
    gf448_sqr_n(&x32, &x16, 16); gf448_mul(&x32, &x32, &x16); // 2^32 - 1
    gf448_sqr_n(&x64, &x32, 32); gf448_mul(&x64, &x64, &x32); // 2^64 - 1

    // 2^112 - 1 = ((2^64 - 1) << 48) | (2^48 - 1)
    gf448_t x48;
    gf448_sqr_n(&x48, &x32, 16); gf448_mul(&x48, &x48, &x16);
    gf448_sqr_n(&x112, &x64, 48); gf448_mul(&x112, &x112, &x48);

    // 2^224 - 1
    gf448_sqr_n(&x224, &x112, 112); gf448_mul(&x224, &x224, &x112);

    // (2^224 - 1) * 2^222
    gf448_sqr_n(r, &x224, 222);

    gf448_sqr(&chk, r);
    return gf448_eq(&chk, a);
}

void gf448_from_bytes(gf448_t *r, const uint8_t b[56]) {
    for (int i = 0; i < 8; i++) {
        uint64_t v = 0;
        const uint8_t *p = b + i * 7;
        for (int k = 0; k < 7; k++) {
            v |= (uint64_t)p[k] << (k * 8);
        }
        r->l[i] = v;
    }
}

void gf448_to_bytes(uint8_t b[56], const gf448_t *a) {
    gf448_t c = *a;
    gf448_canon(&c);
    for (int i = 0; i < 8; i++) {
        uint64_t v = c.l[i];
        uint8_t *p = b + i * 7;
        for (int k = 0; k < 7; k++) {
            p[k] = (uint8_t)(v >> (k * 8));
        }
    }
}
