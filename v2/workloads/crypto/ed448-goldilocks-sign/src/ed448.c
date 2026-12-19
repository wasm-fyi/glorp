#include "ed448.h"
#include "shake256.h"

// RFC 8032 Ed448 basepoint B (8-limb radix-2^56)
static const gf448_t ED448_BX = {{
    0x26a82bc70cc05eULL, 0x80e18b00938e26ULL, 0xf72ab66511433bULL, 0xa3d3a46412ae1aULL,
    0x0f1767ea6de324ULL, 0x36da9e14657047ULL, 0xed221d15a622bfULL, 0x4f1970c66bed0dULL
}};

static const gf448_t ED448_BY = {{
    0x08795bf230fa14ULL, 0x132c4ed7c8ad98ULL, 0x1ce67c39c4fdbdULL, 0x05a0c2d73ad3ffULL,
    0xa3984087789c1eULL, 0xc7624bea73736cULL, 0x248876203756c9ULL, 0x693f46716eb6bcULL
}};

// Group order L (little-endian 7x 64-bit limbs)
static const uint64_t ED448_L[7] = {
    0x2378c292ab5844f3ULL, 0x216cc2728dc58f55ULL, 0xc44edb49aed63690ULL,
    0xffffffff7cca23e9ULL, 0xffffffffffffffffULL, 0xffffffffffffffffULL,
    0x3fffffffffffffffULL
};

static const int32_t ED448_D = -39081;

static void point_identity(ed448_point_t *p) {
    gf448_zero(&p->x);
    gf448_one(&p->y);
    gf448_one(&p->z);
}

static void point_neg(ed448_point_t *r, const ed448_point_t *p) {
    gf448_neg(&r->x, &p->x);
    gf448_copy(&r->y, &p->y);
    gf448_copy(&r->z, &p->z);
}

static void point_double(ed448_point_t *r, const ed448_point_t *p) {
    gf448_t b, c, d, e, h, j, xy;
    gf448_add(&xy, &p->x, &p->y);
    gf448_sqr(&b, &xy);
    gf448_sqr(&c, &p->x);
    gf448_sqr(&d, &p->y);
    gf448_add(&e, &c, &d);
    gf448_sqr(&h, &p->z);
    gf448_add(&h, &h, &h);
    gf448_sub(&j, &e, &h);

    gf448_t be, cd;
    gf448_sub(&be, &b, &e);
    gf448_sub(&cd, &c, &d);
    gf448_mul(&r->x, &be, &j);
    gf448_mul(&r->y, &e, &cd);
    gf448_mul(&r->z, &e, &j);
}

static void point_add(ed448_point_t *r, const ed448_point_t *p, const ed448_point_t *q) {
    gf448_t a, b, c, d, e, f, g, h, t1, t2;
    gf448_mul(&a, &p->z, &q->z);
    gf448_sqr(&b, &a);
    gf448_mul(&c, &p->x, &q->x);
    gf448_mul(&d, &p->y, &q->y);
    gf448_mul(&t1, &c, &d);
    gf448_mul_i32(&e, &t1, ED448_D);
    gf448_sub(&f, &b, &e);
    gf448_add(&g, &b, &e);

    gf448_add(&t1, &p->x, &p->y);
    gf448_add(&t2, &q->x, &q->y);
    gf448_mul(&h, &t1, &t2);
    gf448_sub(&h, &h, &c);
    gf448_sub(&h, &h, &d);

    gf448_mul(&t1, &a, &f);
    gf448_mul(&r->x, &t1, &h);

    gf448_sub(&t2, &d, &c);
    gf448_mul(&t1, &a, &g);
    gf448_mul(&r->y, &t1, &t2);

    gf448_mul(&r->z, &f, &g);
}

// 4-bit signed Booth recoding scalar multiplication: k is 56-byte little-endian scalar
static void point_scalarmul(ed448_point_t *r, const ed448_point_t *base, const uint8_t k[56]) {
    // Precompute table[1..8] = [1..8] * base
    ed448_point_t tbl[9];
    point_identity(&tbl[0]);
    __builtin_memcpy(&tbl[1], base, sizeof(ed448_point_t));
    for (int i = 2; i <= 8; i++) {
        point_add(&tbl[i], &tbl[i - 1], base);
    }

    // Recode 56 bytes = 112 4-bit nibbles into signed digits in [-8, 8]
    int8_t digits[113];
    int carry = 0;
    for (int i = 0; i < 112; i++) {
        int nib = (i & 1) ? (k[i >> 1] >> 4) : (k[i >> 1] & 0x0f);
        nib += carry;
        if (nib >= 8) {
            digits[i] = (int8_t)(nib - 16);
            carry = 1;
        } else {
            digits[i] = (int8_t)nib;
            carry = 0;
        }
    }
    digits[112] = (int8_t)carry;

    point_identity(r);
    for (int i = 112; i >= 0; i--) {
        if (i < 112) {
            for (int s = 0; s < 4; s++) point_double(r, r);
        }
        int32_t d = (int32_t)digits[i]; // sign-extended int8_t -> int32_t
        if (d > 0) {
            point_add(r, r, &tbl[d]);
        } else if (d < 0) {
            ed448_point_t neg;
            point_neg(&neg, &tbl[-d]);
            point_add(r, r, &neg);
        }
    }
}

static void point_encode(uint8_t out[57], const ed448_point_t *p) {
    gf448_t zi, ax, ay;
    gf448_inv(&zi, &p->z);
    gf448_mul(&ax, &p->x, &zi);
    gf448_mul(&ay, &p->y, &zi);
    gf448_canon(&ax);
    gf448_canon(&ay);
    gf448_to_bytes(out, &ay);
    out[56] = (uint8_t)((ax.l[0] & 1ULL) << 7);
}

static int point_decode(ed448_point_t *p, const uint8_t in[57]) {
    if ((in[56] & 0x7f) != 0) return 0;
    uint8_t x_lsb = (in[56] >> 7) & 1;

    gf448_t y;
    gf448_from_bytes(&y, in);
    // Check canonical y < p
    gf448_t yc = y;
    gf448_canon(&yc);
    if (!gf448_eq(&y, &yc)) {
        // Also ensure input wasn't >= p
        uint8_t canon_bytes[56];
        gf448_to_bytes(canon_bytes, &yc);
        for (int i = 0; i < 56; i++) {
            if (canon_bytes[i] != in[i]) return 0;
        }
    }

    // x^2 = (y^2 - 1) / (d*y^2 - 1)
    gf448_t y2, one, num, den, den_inv, x2, x;
    gf448_one(&one);
    gf448_sqr(&y2, &y);
    gf448_sub(&num, &y2, &one);
    gf448_mul_i32(&den, &y2, ED448_D);
    gf448_sub(&den, &den, &one);
    if (gf448_is_zero(&den)) return 0;
    gf448_inv(&den_inv, &den);
    gf448_mul(&x2, &num, &den_inv);

    if (gf448_is_zero(&x2)) {
        if (x_lsb != 0) return 0;
        gf448_zero(&x);
    } else {
        if (!gf448_sqrt(&x, &x2)) return 0;
        gf448_canon(&x);
        if ((x.l[0] & 1ULL) != x_lsb) {
            gf448_neg(&x, &x);
            gf448_canon(&x);
        }
    }

    p->x = x;
    p->y = y;
    gf448_one(&p->z);
    return 1;
}

static int point_eq(const ed448_point_t *p, const ed448_point_t *q) {
    gf448_t lhs, rhs;
    gf448_mul(&lhs, &p->x, &q->z);
    gf448_mul(&rhs, &q->x, &p->z);
    if (!gf448_eq(&lhs, &rhs)) return 0;
    gf448_mul(&lhs, &p->y, &q->z);
    gf448_mul(&rhs, &q->y, &p->z);
    return gf448_eq(&lhs, &rhs);
}

// Scalar reduction mod L for up to 114-byte (912-bit) little-endian input
static void sc_reduce_words(uint8_t out[57], const uint64_t *in, size_t nwords) {
    uint64_t w[16];
    __builtin_memset(w, 0, sizeof(w));
    for (size_t i = 0; i < nwords && i < 16; i++) w[i] = in[i];

    // Shift-and-subtract L from top bit (nwords*64 - 1) down to 446
    int total_bits = (int)(nwords * 64);
    for (int shift = total_bits - 446; shift >= 0; shift--) {
        int word_off = shift >> 6;
        int bit_off = shift & 63;

        uint64_t shifted_L[16];
        __builtin_memset(shifted_L, 0, sizeof(shifted_L));
        for (int i = 0; i < 7; i++) {
            shifted_L[i + word_off] |= ED448_L[i] << bit_off;
            if (bit_off > 0 && i + word_off + 1 < 16) {
                shifted_L[i + word_off + 1] |= ED448_L[i] >> (64 - bit_off);
            }
        }

        // Compare w >= shifted_L
        int ge = 1;
        for (int i = 15; i >= 0; i--) {
            if (w[i] < shifted_L[i]) { ge = 0; break; }
            if (w[i] > shifted_L[i]) { ge = 1; break; }
        }
        if (ge) {
            uint64_t borrow = 0;
            for (int i = 0; i < 16; i++) {
                uint64_t av = w[i];
                uint64_t bv = shifted_L[i] + borrow;
                if (av < bv || (borrow && shifted_L[i] == 0xFFFFFFFFFFFFFFFFULL)) {
                    w[i] = av - bv;
                    borrow = 1;
                } else {
                    w[i] = av - bv;
                    borrow = 0;
                }
            }
        }
    }

    __builtin_memset(out, 0, 57);
    for (int i = 0; i < 56; i++) {
        out[i] = (uint8_t)(w[i >> 3] >> ((i & 7) * 8));
    }
}

static void sc_reduce_bytes114(uint8_t out[57], const uint8_t in[114]) {
    uint64_t w[15];
    __builtin_memset(w, 0, sizeof(w));
    for (int i = 0; i < 114; i++) {
        w[i >> 3] |= (uint64_t)in[i] << ((i & 7) * 8);
    }
    sc_reduce_words(out, w, 15);
}

static void sc_muladd(uint8_t out[57], const uint8_t a[57], const uint8_t b[57], const uint8_t c[57]) {
    uint64_t aw[7] = {0}, bw[7] = {0}, cw[7] = {0}, prod[15] = {0};
    for (int i = 0; i < 56; i++) {
        aw[i >> 3] |= (uint64_t)a[i] << ((i & 7) * 8);
        bw[i >> 3] |= (uint64_t)b[i] << ((i & 7) * 8);
        cw[i >> 3] |= (uint64_t)c[i] << ((i & 7) * 8);
    }
    for (int i = 0; i < 7; i++) {
        uint64_t carry = cw[i];
        uint64_t a0 = (uint32_t)aw[i], a1 = aw[i] >> 32;
        for (int j = 0; j < 7; j++) {
            uint64_t b0 = (uint32_t)bw[j], b1 = bw[j] >> 32;
            uint64_t p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
            uint64_t mid = (p00 >> 32) + (uint32_t)p01 + (uint32_t)p10;
            uint64_t plo = (p00 & 0xFFFFFFFFULL) | (mid << 32);
            uint64_t phi = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
            unsigned __int128 sum = (unsigned __int128)plo + prod[i + j] + carry;
            prod[i + j] = (uint64_t)sum;
            carry = phi + (uint64_t)(sum >> 64);
        }
        prod[i + 7] += carry;
    }
    sc_reduce_words(out, prod, 15);
}

static int sc_is_canonical(const uint8_t s[57]) {
    if (s[56] != 0) return 0;
    uint64_t sw[7] = {0};
    for (int i = 0; i < 56; i++) {
        sw[i >> 3] |= (uint64_t)s[i] << ((i & 7) * 8);
    }
    for (int i = 6; i >= 0; i--) {
        if (sw[i] < ED448_L[i]) return 1;
        if (sw[i] > ED448_L[i]) return 0;
    }
    return 0;
}

static void absorb_dom4(shake256_ctx_t *ctx) {
    static const uint8_t DOM4[10] = { 'S','i','g','E','d','4','4','8', 0x00, 0x00 };
    shake256_absorb(ctx, DOM4, 10);
}

static void derive_secret_and_prefix(uint8_t s_out[57], uint8_t prefix_out[57], const uint8_t sk[57]) {
    uint8_t h[114];
    shake256_ctx_t ctx;
    shake256_init(&ctx);
    shake256_absorb(&ctx, sk, 57);
    shake256_squeeze(&ctx, h, 114);

    __builtin_memcpy(s_out, h, 57);
    s_out[0] &= 0xfc;
    s_out[55] |= 0x80;
    s_out[56] = 0x00;
    __builtin_memcpy(prefix_out, h + 57, 57);
}

void ed448_pubkey(uint8_t pk[57], const uint8_t sk[57]) {
    uint8_t s[57], prefix[57];
    derive_secret_and_prefix(s, prefix, sk);

    ed448_point_t base = { ED448_BX, ED448_BY, {{1,0,0,0,0,0,0,0}} };
    ed448_point_t A;
    point_scalarmul(&A, &base, s);
    point_encode(pk, &A);
}

void ed448_sign(uint8_t sig[114], const uint8_t sk[57], const uint8_t pk[57], const uint8_t *msg, size_t mlen) {
    uint8_t s[57], prefix[57];
    derive_secret_and_prefix(s, prefix, sk);

    uint8_t r_raw[114], r_sc[57];
    shake256_ctx_t ctx;
    shake256_init(&ctx);
    absorb_dom4(&ctx);
    shake256_absorb(&ctx, prefix, 57);
    shake256_absorb(&ctx, msg, mlen);
    shake256_squeeze(&ctx, r_raw, 114);
    sc_reduce_bytes114(r_sc, r_raw);

    ed448_point_t base = { ED448_BX, ED448_BY, {{1,0,0,0,0,0,0,0}} };
    ed448_point_t R;
    point_scalarmul(&R, &base, r_sc);
    point_encode(sig, &R);

    uint8_t k_raw[114], k_sc[57];
    shake256_init(&ctx);
    absorb_dom4(&ctx);
    shake256_absorb(&ctx, sig, 57);
    shake256_absorb(&ctx, pk, 57);
    shake256_absorb(&ctx, msg, mlen);
    shake256_squeeze(&ctx, k_raw, 114);
    sc_reduce_bytes114(k_sc, k_raw);

    sc_muladd(sig + 57, k_sc, s, r_sc);
}

int ed448_verify(const uint8_t pk[57], const uint8_t *msg, size_t mlen, const uint8_t sig[114]) {
    if (!sc_is_canonical(sig + 57)) return 0;

    ed448_point_t A, R;
    if (!point_decode(&A, pk)) return 0;
    if (!point_decode(&R, sig)) return 0;

    uint8_t k_raw[114], k_sc[57];
    shake256_ctx_t ctx;
    shake256_init(&ctx);
    absorb_dom4(&ctx);
    shake256_absorb(&ctx, sig, 57);
    shake256_absorb(&ctx, pk, 57);
    shake256_absorb(&ctx, msg, mlen);
    shake256_squeeze(&ctx, k_raw, 114);
    sc_reduce_bytes114(k_sc, k_raw);

    ed448_point_t base = { ED448_BX, ED448_BY, {{1,0,0,0,0,0,0,0}} };
    ed448_point_t lhs, rhs, kA;
    point_scalarmul(&lhs, &base, sig + 57);
    point_scalarmul(&kA, &A, k_sc);
    point_add(&rhs, &R, &kA);
    return point_eq(&lhs, &rhs);
}

int ed448_self_check_curve(void) {
    // Check basepoint satisfies x^2 + y^2 == 1 + d * x^2 * y^2
    gf448_t x2, y2, lhs, rhs, one, dxy;
    gf448_one(&one);
    gf448_sqr(&x2, &ED448_BX);
    gf448_sqr(&y2, &ED448_BY);
    gf448_add(&lhs, &x2, &y2);
    gf448_mul(&dxy, &x2, &y2);
    gf448_mul_i32(&dxy, &dxy, ED448_D);
    gf448_add(&rhs, &one, &dxy);
    return gf448_eq(&lhs, &rhs);
}
