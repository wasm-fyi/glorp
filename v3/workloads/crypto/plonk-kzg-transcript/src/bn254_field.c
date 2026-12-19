#include "bn254_field.h"
#include <string.h>

const u256_t BN254_P = {{ 0x3c208c16d87cfd47ULL, 0x97816a916871ca8dULL, 0xb85045b68181585dULL, 0x30644e72e131a029ULL }};
static const u256_t BN254_P_R2 = {{ 0xf32cfc5b538afa89ULL, 0xb5e71911d44501fbULL, 0x47ab1eff0a417ff6ULL, 0x06d89f71cab8351fULL }};
static const uint64_t BN254_P_N0INV = 0x87d20782e4866389ULL;
/* R mod p */
const u256_t BN254_P_ONE = {{ 0xd35d438dc58f0d9dULL, 0x0a78eb28f5c70b3dULL, 0x666ea36f7879462cULL, 0x0e0a77c19a07df2fULL }};

const u256_t BN254_R = {{ 0x43e1f593f0000001ULL, 0x2833e84879b97091ULL, 0xb85045b68181585dULL, 0x30644e72e131a029ULL }};
static const u256_t BN254_R_R2 = {{ 0x1bb8e645ae216da7ULL, 0x53fe3ab1e35c59e3ULL, 0x8c49833d53bb8085ULL, 0x0216d0b17f4e44a5ULL }};
static const uint64_t BN254_R_N0INV = 0xc2e1f593efffffffULL;
/* R mod r */
const u256_t BN254_R_ONE = {{ 0xac96341c4ffffffbULL, 0x36fc76959f60cd29ULL, 0x666ea36f7879462eULL, 0x0e0a77c19a07df2fULL }};

/* Primitive 16th root of unity in Fr (plain form, converted to Mont when needed) */
const u256_t BN254_OMEGA16 = {{ 0xb11509c6e306460bULL, 0x996dfbe1174efb98ULL, 0x1c6e4f4594dd508cULL, 0x21082ca216cbbf4eULL }};

const u256_t BN254_B_TWIST0 = {{ 0x3267e6dc24a138e5ULL, 0xb5b4c5e559dbefa3ULL, 0x81be18991be06ac3ULL, 0x2b149d40ceb8aaaeULL }};
const u256_t BN254_B_TWIST1 = {{ 0xe4a2bd0685c315d2ULL, 0xa74fa084e52d1852ULL, 0xcd2cafadeed8fdf4ULL, 0x009713b03af0fed4ULL }};

const fp2_t BN254_G2_X = {
    {{ 0x46debd5cd992f6edULL, 0x674322d4f75edaddULL, 0x426a00665e5c4479ULL, 0x1800deef121f1e76ULL }},
    {{ 0x97e485b7aef312c2ULL, 0xf1aa493335a9e712ULL, 0x7260bfb731fb5d25ULL, 0x198e9393920d483aULL }}
};
const fp2_t BN254_G2_Y = {
    {{ 0x4ce6cc0166fa7daaULL, 0xe3d1e7690c43d37bULL, 0x4aab71808dcb408fULL, 0x12c85ea5db8c6debULL }},
    {{ 0x55acdadcd122975bULL, 0xbc4b313370b38ef3ULL, 0xec9e99ad690c3395ULL, 0x090689d0585ff075ULL }}
};

/* Frobenius gamma1[0..4] = xi^((p-1)*(1..5)/6) in plain Fp2 */
static const fp2_t GAMMA1_PLAIN[5] = {
    {
        {{ 0xd60b35dadcc9e470ULL, 0x5c521e08292f2176ULL, 0xe8b99fdd76e68b60ULL, 0x1284b71c2865a7dfULL }},
        {{ 0xca5cf05f80f362acULL, 0x747992778eeec7e5ULL, 0xa6327cfe12150b8eULL, 0x246996f3b4fae7e6ULL }}
    },
    {
        {{ 0x99e39557176f553dULL, 0xb78cc310c2c3330cULL, 0x4c0bec3cf559b143ULL, 0x2fb347984f7911f7ULL }},
        {{ 0x1665d51c640fcba2ULL, 0x32ae2a1d0b7c9dceULL, 0x4ba4cc8bd75a0794ULL, 0x16c9e55061ebae20ULL }}
    },
    {
        {{ 0xdc54014671a0135aULL, 0xdbaae0eda9c95998ULL, 0xdc5ec698b6e2f9b9ULL, 0x063cf305489af5dcULL }},
        {{ 0x82d37f632623b0e3ULL, 0x21807dc98fa25bd2ULL, 0x0704b5a7ec796f2bULL, 0x07c03cbcac41049aULL }}
    },
    {
        {{ 0x848a1f55921ea762ULL, 0xd33365f7be94ec72ULL, 0x80f3c0b75a181e84ULL, 0x05b54f5e64eea801ULL }},
        {{ 0xc13b4711cd2b8126ULL, 0x3685d2ea1bdec763ULL, 0x9f3a80b03b0b1c92ULL, 0x2c145edbe7fd8aeeULL }}
    },
    {
        {{ 0x2ea2c810eab7692fULL, 0x425c459b55aa1bd3ULL, 0xe93a3661a4353ff4ULL, 0x0183c1e74f798649ULL }},
        {{ 0x24c6b8ee6e0c2c4bULL, 0xb080cb99678e2ac0ULL, 0xa27fb246c7729f7dULL, 0x12acf2ca76fd0675ULL }}
    }
};

static inline __uint128_t mul64_128(uint64_t a, uint64_t b) {
    uint64_t a0 = (uint32_t)a, a1 = a >> 32;
    uint64_t b0 = (uint32_t)b, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    return (__uint128_t)p00 + (((__uint128_t)p01 + (__uint128_t)p10) << 32) + ((__uint128_t)p11 << 64);
}

static inline bool u256_gte(const u256_t *a, const u256_t *b) {
    for (int i = 3; i >= 0; i--) {
        if (a->v[i] != b->v[i]) return a->v[i] > b->v[i];
    }
    return true;
}

static inline void u256_sub_raw(u256_t *out, const u256_t *a, const u256_t *b) {
    uint64_t borrow = 0;
    for (int i = 0; i < 4; i++) {
        __uint128_t sub = (__uint128_t)b->v[i] + borrow;
        uint64_t under = (uint64_t)((__uint128_t)a->v[i] < sub);
        out->v[i] = (uint64_t)(((__uint128_t)a->v[i] + ((__uint128_t)1 << 64)) - sub);
        borrow = under;
    }
}

static void mod_add(u256_t *out, const u256_t *a, const u256_t *b, const u256_t *m) {
    uint64_t carry = 0;
    u256_t s;
    for (int i = 0; i < 4; i++) {
        __uint128_t sum = (__uint128_t)a->v[i] + b->v[i] + carry;
        s.v[i] = (uint64_t)sum;
        carry = (uint64_t)(sum >> 64);
    }
    if (carry || u256_gte(&s, m)) {
        u256_sub_raw(out, &s, m);
    } else {
        *out = s;
    }
}

static void mod_sub(u256_t *out, const u256_t *a, const u256_t *b, const u256_t *m) {
    uint64_t borrow = 0;
    u256_t d;
    for (int i = 0; i < 4; i++) {
        __uint128_t sub = (__uint128_t)b->v[i] + borrow;
        uint64_t under = (uint64_t)((__uint128_t)a->v[i] < sub);
        d.v[i] = (uint64_t)(((__uint128_t)a->v[i] + ((__uint128_t)1 << 64)) - sub);
        borrow = under;
    }
    if (borrow) {
        uint64_t carry = 0;
        for (int i = 0; i < 4; i++) {
            __uint128_t sum = (__uint128_t)d.v[i] + m->v[i] + carry;
            out->v[i] = (uint64_t)sum;
            carry = (uint64_t)(sum >> 64);
        }
    } else {
        *out = d;
    }
}

static void mod_mont_mul(u256_t *out, const u256_t *a, const u256_t *b, const u256_t *m, uint64_t n0inv) {
    uint64_t t[6] = {0, 0, 0, 0, 0, 0};
    for (int i = 0; i < 4; i++) {
        uint64_t c = 0;
        for (int j = 0; j < 4; j++) {
            __uint128_t prod = mul64_128(a->v[i], b->v[j]) + t[j] + c;
            t[j] = (uint64_t)prod;
            c = (uint64_t)(prod >> 64);
        }
        __uint128_t s_hi = (__uint128_t)t[4] + c;
        t[4] = (uint64_t)s_hi;
        t[5] = (uint64_t)(s_hi >> 64);

        uint64_t k = t[0] * n0inv;
        __uint128_t p0 = mul64_128(k, m->v[0]) + t[0];
        c = (uint64_t)(p0 >> 64);

        for (int j = 1; j < 4; j++) {
            __uint128_t prod = mul64_128(k, m->v[j]) + t[j] + c;
            t[j - 1] = (uint64_t)prod;
            c = (uint64_t)(prod >> 64);
        }
        __uint128_t s_end = (__uint128_t)t[4] + c;
        t[3] = (uint64_t)s_end;
        t[4] = t[5] + (uint64_t)(s_end >> 64);
        t[5] = 0;
    }
    u256_t r;
    for (int i = 0; i < 4; i++) r.v[i] = t[i];
    if (t[4] || u256_gte(&r, m)) {
        u256_sub_raw(out, &r, m);
    } else {
        *out = r;
    }
}

static void mod_pow_u256(u256_t *out, const u256_t *base_m, const u256_t *exp, const u256_t *m, uint64_t n0inv, const u256_t *one_m) {
    u256_t acc = *one_m;
    u256_t b = *base_m;
    for (int i = 0; i < 256; i++) {
        if ((exp->v[i >> 6] >> (i & 63)) & 1ULL) {
            mod_mont_mul(&acc, &acc, &b, m, n0inv);
        }
        mod_mont_mul(&b, &b, &b, m, n0inv);
    }
    *out = acc;
}

bool u256_is_zero(const u256_t *a) {
    return (a->v[0] | a->v[1] | a->v[2] | a->v[3]) == 0;
}

bool u256_eq(const u256_t *a, const u256_t *b) {
    return ((a->v[0] ^ b->v[0]) | (a->v[1] ^ b->v[1]) | (a->v[2] ^ b->v[2]) | (a->v[3] ^ b->v[3])) == 0;
}

void u256_to_be(uint8_t out[32], const u256_t *a) {
    for (int i = 0; i < 4; i++) {
        uint64_t w = a->v[3 - i];
        for (int j = 0; j < 8; j++) {
            out[i * 8 + j] = (uint8_t)(w >> (56 - 8 * j));
        }
    }
}

void u256_from_be(u256_t *out, const uint8_t in[32]) {
    for (int i = 0; i < 4; i++) {
        uint64_t w = 0;
        for (int j = 0; j < 8; j++) {
            w = (w << 8) | in[i * 8 + j];
        }
        out->v[3 - i] = w;
    }
}

/* Fp */
void fp_zero(u256_t *out) { memset(out, 0, sizeof(*out)); }
void fp_one(u256_t *out) { *out = BN254_P_ONE; }
void fp_from_u64(u256_t *out, uint64_t x) {
    u256_t t = {{ x, 0, 0, 0 }};
    fp_to_mont(out, &t);
}
void fp_to_mont(u256_t *out, const u256_t *a) { mod_mont_mul(out, a, &BN254_P_R2, &BN254_P, BN254_P_N0INV); }
void fp_from_mont(u256_t *out, const u256_t *a) {
    static const u256_t one = {{1, 0, 0, 0}};
    mod_mont_mul(out, a, &one, &BN254_P, BN254_P_N0INV);
}
void fp_add(u256_t *out, const u256_t *a, const u256_t *b) { mod_add(out, a, b, &BN254_P); }
void fp_sub(u256_t *out, const u256_t *a, const u256_t *b) { mod_sub(out, a, b, &BN254_P); }
void fp_neg(u256_t *out, const u256_t *a) {
    u256_t z = {{0, 0, 0, 0}};
    mod_sub(out, &z, a, &BN254_P);
}
void fp_mul(u256_t *out, const u256_t *a, const u256_t *b) { mod_mont_mul(out, a, b, &BN254_P, BN254_P_N0INV); }
void fp_sq(u256_t *out, const u256_t *a) { mod_mont_mul(out, a, a, &BN254_P, BN254_P_N0INV); }
void fp_inv(u256_t *out, const u256_t *a) {
    u256_t pm2 = BN254_P;
    pm2.v[0] -= 2ULL;
    mod_pow_u256(out, a, &pm2, &BN254_P, BN254_P_N0INV, &BN254_P_ONE);
}

/* Fr */
void fr_zero(u256_t *out) { memset(out, 0, sizeof(*out)); }
void fr_one(u256_t *out) { *out = BN254_R_ONE; }
void fr_from_u64(u256_t *out, uint64_t x) {
    u256_t t = {{ x, 0, 0, 0 }};
    fr_to_mont(out, &t);
}
void fr_from_be_reduce(u256_t *out, const uint8_t in[32]) {
    u256_t t;
    u256_from_be(&t, in);
    t.v[3] &= 0x1fffffffffffffffULL; /* < 2^253 < BN254_R */
    fr_to_mont(out, &t);
}
void fr_to_mont(u256_t *out, const u256_t *a) { mod_mont_mul(out, a, &BN254_R_R2, &BN254_R, BN254_R_N0INV); }
void fr_from_mont(u256_t *out, const u256_t *a) {
    static const u256_t one = {{1, 0, 0, 0}};
    mod_mont_mul(out, a, &one, &BN254_R, BN254_R_N0INV);
}
void fr_add(u256_t *out, const u256_t *a, const u256_t *b) { mod_add(out, a, b, &BN254_R); }
void fr_sub(u256_t *out, const u256_t *a, const u256_t *b) { mod_sub(out, a, b, &BN254_R); }
void fr_neg(u256_t *out, const u256_t *a) {
    u256_t z = {{0, 0, 0, 0}};
    mod_sub(out, &z, a, &BN254_R);
}
void fr_mul(u256_t *out, const u256_t *a, const u256_t *b) { mod_mont_mul(out, a, b, &BN254_R, BN254_R_N0INV); }
void fr_sq(u256_t *out, const u256_t *a) { mod_mont_mul(out, a, a, &BN254_R, BN254_R_N0INV); }
void fr_pow_u64(u256_t *out, const u256_t *base, uint64_t exp) {
    u256_t acc = BN254_R_ONE;
    u256_t b = *base;
    while (exp) {
        if (exp & 1ULL) fr_mul(&acc, &acc, &b);
        fr_sq(&b, &b);
        exp >>= 1;
    }
    *out = acc;
}
void fr_inv(u256_t *out, const u256_t *a) {
    u256_t rm2 = BN254_R;
    /* R.v[0] = 0x43e1f593f0000001 -> borrow-safe sub 2 */
    u256_t two = {{2, 0, 0, 0}};
    u256_sub_raw(&rm2, &BN254_R, &two);
    mod_pow_u256(out, a, &rm2, &BN254_R, BN254_R_N0INV, &BN254_R_ONE);
}

/* Fp2 */
void fp2_zero(fp2_t *out) { fp_zero(&out->c0); fp_zero(&out->c1); }
void fp2_one(fp2_t *out) { fp_one(&out->c0); fp_zero(&out->c1); }
bool fp2_eq(const fp2_t *a, const fp2_t *b) { return u256_eq(&a->c0, &b->c0) && u256_eq(&a->c1, &b->c1); }
bool fp2_is_zero(const fp2_t *a) { return u256_is_zero(&a->c0) && u256_is_zero(&a->c1); }
void fp2_add(fp2_t *out, const fp2_t *a, const fp2_t *b) { fp_add(&out->c0, &a->c0, &b->c0); fp_add(&out->c1, &a->c1, &b->c1); }
void fp2_sub(fp2_t *out, const fp2_t *a, const fp2_t *b) { fp_sub(&out->c0, &a->c0, &b->c0); fp_sub(&out->c1, &a->c1, &b->c1); }
void fp2_neg(fp2_t *out, const fp2_t *a) { fp_neg(&out->c0, &a->c0); fp_neg(&out->c1, &a->c1); }
void fp2_conj(fp2_t *out, const fp2_t *a) { out->c0 = a->c0; fp_neg(&out->c1, &a->c1); }

void fp2_mul(fp2_t *out, const fp2_t *a, const fp2_t *b) {
    u256_t t0, t1, s0, s1, c0, c1;
    fp_mul(&t0, &a->c0, &b->c0);
    fp_mul(&t1, &a->c1, &b->c1);
    fp_add(&s0, &a->c0, &a->c1);
    fp_add(&s1, &b->c0, &b->c1);
    fp_mul(&c1, &s0, &s1);
    fp_sub(&c1, &c1, &t0);
    fp_sub(&c1, &c1, &t1);
    fp_sub(&c0, &t0, &t1);
    out->c0 = c0;
    out->c1 = c1;
}

void fp2_sq(fp2_t *out, const fp2_t *a) {
    u256_t ab, a_p_b, a_m_b;
    fp_mul(&ab, &a->c0, &a->c1);
    fp_add(&a_p_b, &a->c0, &a->c1);
    fp_sub(&a_m_b, &a->c0, &a->c1);
    fp_mul(&out->c0, &a_p_b, &a_m_b);
    fp_add(&out->c1, &ab, &ab);
}

/* Multiply by xi = 9 + u: (a0 + a1*u)*(9 + u) = (9*a0 - a1) + (a0 + 9*a1)*u */
void fp2_mul_xi(fp2_t *out, const fp2_t *a) {
    u256_t t0, t1, c0, c1;
    fp_add(&t0, &a->c0, &a->c0); /* 2 */
    fp_add(&t0, &t0, &t0);       /* 4 */
    fp_add(&t0, &t0, &t0);       /* 8 */
    fp_add(&t0, &t0, &a->c0);    /* 9*a0 */
    fp_sub(&c0, &t0, &a->c1);

    fp_add(&t1, &a->c1, &a->c1);
    fp_add(&t1, &t1, &t1);
    fp_add(&t1, &t1, &t1);
    fp_add(&t1, &t1, &a->c1);    /* 9*a1 */
    fp_add(&c1, &a->c0, &t1);

    out->c0 = c0;
    out->c1 = c1;
}

void fp2_inv(fp2_t *out, const fp2_t *a) {
    u256_t n0, n1, den, inv;
    fp_sq(&n0, &a->c0);
    fp_sq(&n1, &a->c1);
    fp_add(&den, &n0, &n1);
    fp_inv(&inv, &den);
    fp_mul(&out->c0, &a->c0, &inv);
    fp_neg(&out->c1, &a->c1);
    fp_mul(&out->c1, &out->c1, &inv);
}

/* Fp6 */
void fp6_zero(fp6_t *out) { fp2_zero(&out->c0); fp2_zero(&out->c1); fp2_zero(&out->c2); }
void fp6_add(fp6_t *out, const fp6_t *a, const fp6_t *b) {
    fp2_add(&out->c0, &a->c0, &b->c0);
    fp2_add(&out->c1, &a->c1, &b->c1);
    fp2_add(&out->c2, &a->c2, &b->c2);
}
void fp6_sub(fp6_t *out, const fp6_t *a, const fp6_t *b) {
    fp2_sub(&out->c0, &a->c0, &b->c0);
    fp2_sub(&out->c1, &a->c1, &b->c1);
    fp2_sub(&out->c2, &a->c2, &b->c2);
}
void fp6_neg(fp6_t *out, const fp6_t *a) {
    fp2_neg(&out->c0, &a->c0);
    fp2_neg(&out->c1, &a->c1);
    fp2_neg(&out->c2, &a->c2);
}

void fp6_mul(fp6_t *out, const fp6_t *a, const fp6_t *b) {
    fp2_t t0, t1, t2, s0, s1, p, r0, r1, r2;
    fp2_mul(&t0, &a->c0, &b->c0);
    fp2_mul(&t1, &a->c1, &b->c1);
    fp2_mul(&t2, &a->c2, &b->c2);

    fp2_add(&s0, &a->c1, &a->c2);
    fp2_add(&s1, &b->c1, &b->c2);
    fp2_mul(&p, &s0, &s1);
    fp2_sub(&p, &p, &t1);
    fp2_sub(&p, &p, &t2);
    fp2_mul_xi(&p, &p);
    fp2_add(&r0, &t0, &p);

    fp2_add(&s0, &a->c0, &a->c1);
    fp2_add(&s1, &b->c0, &b->c1);
    fp2_mul(&p, &s0, &s1);
    fp2_sub(&p, &p, &t0);
    fp2_sub(&p, &p, &t1);
    fp2_mul_xi(&s0, &t2);
    fp2_add(&r1, &p, &s0);

    fp2_add(&s0, &a->c0, &a->c2);
    fp2_add(&s1, &b->c0, &b->c2);
    fp2_mul(&p, &s0, &s1);
    fp2_sub(&p, &p, &t0);
    fp2_sub(&p, &p, &t2);
    fp2_add(&r2, &p, &t1);

    out->c0 = r0;
    out->c1 = r1;
    out->c2 = r2;
}

void fp6_mul_v(fp6_t *out, const fp6_t *a) {
    fp2_t c2_xi;
    fp2_mul_xi(&c2_xi, &a->c2);
    out->c2 = a->c1;
    out->c1 = a->c0;
    out->c0 = c2_xi;
}

void fp6_inv(fp6_t *out, const fp6_t *a) {
    fp2_t t0, t1, c0, c1, c2, d0, d1, d2, den, dinv;
    fp2_sq(&t0, &a->c0);
    fp2_mul(&t1, &a->c1, &a->c2);
    fp2_mul_xi(&t1, &t1);
    fp2_sub(&c0, &t0, &t1);

    fp2_sq(&t0, &a->c2);
    fp2_mul_xi(&t0, &t0);
    fp2_mul(&t1, &a->c0, &a->c1);
    fp2_sub(&c1, &t0, &t1);

    fp2_sq(&t0, &a->c1);
    fp2_mul(&t1, &a->c0, &a->c2);
    fp2_sub(&c2, &t0, &t1);

    fp2_mul(&d0, &a->c0, &c0);
    fp2_mul(&d1, &a->c2, &c1);
    fp2_mul(&d2, &a->c1, &c2);
    fp2_add(&d1, &d1, &d2);
    fp2_mul_xi(&d1, &d1);
    fp2_add(&den, &d0, &d1);
    fp2_inv(&dinv, &den);

    fp2_mul(&out->c0, &c0, &dinv);
    fp2_mul(&out->c1, &c1, &dinv);
    fp2_mul(&out->c2, &c2, &dinv);
}

/* Fp12 */
void fp12_one(fp12_t *out) {
    fp6_zero(&out->c0);
    fp6_zero(&out->c1);
    fp2_one(&out->c0.c0);
}

bool fp12_eq(const fp12_t *a, const fp12_t *b) {
    return fp2_eq(&a->c0.c0, &b->c0.c0) && fp2_eq(&a->c0.c1, &b->c0.c1) && fp2_eq(&a->c0.c2, &b->c0.c2) &&
           fp2_eq(&a->c1.c0, &b->c1.c0) && fp2_eq(&a->c1.c1, &b->c1.c1) && fp2_eq(&a->c1.c2, &b->c1.c2);
}

void fp12_conj(fp12_t *out, const fp12_t *a) {
    out->c0 = a->c0;
    fp6_neg(&out->c1, &a->c1);
}

void fp12_mul(fp12_t *out, const fp12_t *a, const fp12_t *b) {
    fp6_t t0, t1, s0, s1, c0, c1;
    fp6_mul(&t0, &a->c0, &b->c0);
    fp6_mul(&t1, &a->c1, &b->c1);
    fp6_mul_v(&s0, &t1);
    fp6_add(&c0, &t0, &s0);

    fp6_add(&s0, &a->c0, &a->c1);
    fp6_add(&s1, &b->c0, &b->c1);
    fp6_mul(&c1, &s0, &s1);
    fp6_sub(&c1, &c1, &t0);
    fp6_sub(&c1, &c1, &t1);

    out->c0 = c0;
    out->c1 = c1;
}

void fp12_sq(fp12_t *out, const fp12_t *a) {
    fp12_mul(out, a, a);
}

void fp12_inv(fp12_t *out, const fp12_t *a) {
    fp6_t t0, t1, den, dinv;
    fp6_mul(&t0, &a->c0, &a->c0);
    fp6_mul(&t1, &a->c1, &a->c1);
    fp6_mul_v(&t1, &t1);
    fp6_sub(&den, &t0, &t1);
    fp6_inv(&dinv, &den);
    fp6_mul(&out->c0, &a->c0, &dinv);
    fp6_mul(&out->c1, &a->c1, &dinv);
    fp6_neg(&out->c1, &out->c1);
}

void fp12_pow_u64(fp12_t *out, const fp12_t *a, uint64_t exp) {
    fp12_t acc;
    fp12_one(&acc);
    fp12_t b = *a;
    while (exp) {
        if (exp & 1ULL) fp12_mul(&acc, &acc, &b);
        fp12_sq(&b, &b);
        exp >>= 1;
    }
    *out = acc;
}

static void get_gamma1_mont(fp2_t g[5]) {
    for (int i = 0; i < 5; i++) {
        fp_to_mont(&g[i].c0, &GAMMA1_PLAIN[i].c0);
        fp_to_mont(&g[i].c1, &GAMMA1_PLAIN[i].c1);
    }
}

void fp12_frob_p(fp12_t *out, const fp12_t *a) {
    fp2_t g[5];
    get_gamma1_mont(g);
    fp2_t t;

    fp2_conj(&out->c0.c0, &a->c0.c0);
    fp2_conj(&t, &a->c0.c1); fp2_mul(&out->c0.c1, &t, &g[1]);
    fp2_conj(&t, &a->c0.c2); fp2_mul(&out->c0.c2, &t, &g[3]);

    fp2_conj(&t, &a->c1.c0); fp2_mul(&out->c1.c0, &t, &g[0]);
    fp2_conj(&t, &a->c1.c1); fp2_mul(&out->c1.c1, &t, &g[2]);
    fp2_conj(&t, &a->c1.c2); fp2_mul(&out->c1.c2, &t, &g[4]);
}

void fp12_frob_p2(fp12_t *out, const fp12_t *a) {
    fp2_t g1[5], g2[5], gc;
    get_gamma1_mont(g1);
    for (int i = 0; i < 5; i++) {
        fp2_conj(&gc, &g1[i]);
        fp2_mul(&g2[i], &g1[i], &gc);
    }
    out->c0.c0 = a->c0.c0;
    fp2_mul(&out->c0.c1, &a->c0.c1, &g2[1]);
    fp2_mul(&out->c0.c2, &a->c0.c2, &g2[3]);
    fp2_mul(&out->c1.c0, &a->c1.c0, &g2[0]);
    fp2_mul(&out->c1.c1, &a->c1.c1, &g2[2]);
    fp2_mul(&out->c1.c2, &a->c1.c2, &g2[4]);
}

void fp12_frob_p3(fp12_t *out, const fp12_t *a) {
    fp12_t t;
    fp12_frob_p2(&t, a);
    fp12_frob_p(out, &t);
}

void g2_frob_p(fp2_t *qx, fp2_t *qy, const fp2_t *x, const fp2_t *y) {
    fp2_t g1[5], cx, cy;
    get_gamma1_mont(g1);
    fp2_conj(&cx, x);
    fp2_conj(&cy, y);
    fp2_mul(qx, &cx, &g1[1]);
    fp2_mul(qy, &cy, &g1[2]);
}

void g2_frob_p2_neg(fp2_t *qx, fp2_t *qy, const fp2_t *x, const fp2_t *y) {
    fp2_t g1[5], g2_1, g2_2, gc;
    get_gamma1_mont(g1);
    fp2_conj(&gc, &g1[1]); fp2_mul(&g2_1, &g1[1], &gc);
    fp2_conj(&gc, &g1[2]); fp2_mul(&g2_2, &g1[2], &gc);
    fp2_mul(qx, x, &g2_1);
    fp2_mul(qy, y, &g2_2);
    fp2_neg(qy, qy);
}
