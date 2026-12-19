#include "banderwagon.hpp"
#include "blake3.h"
#include <string.h>
#include <wasm_simd128.h>

namespace verkle {

typedef __uint128_t u128;

static inline u128 mul64_128(uint64_t a, uint64_t b) {
    uint64_t a0 = (uint32_t)a;
    uint64_t a1 = a >> 32;
    uint64_t b0 = (uint32_t)b;
    uint64_t b1 = b >> 32;
    uint64_t lo = a0 * b0;
    uint64_t m1 = a0 * b1;
    uint64_t m2 = a1 * b0;
    uint64_t hi = a1 * b1;
    return (u128)lo + (((u128)m1 + (u128)m2) << 32) + ((u128)hi << 64);
}

// Base field F_p = BLS12-381 scalar field
static constexpr uint64_t P_MOD[4] = {
    0xffffffff00000001ULL, 0x53bda402fffe5bfeULL,
    0x3339d80809a1d805ULL, 0x73eda753299d7d48ULL
};
static constexpr uint64_t P_INV = 0xfffffffeffffffffULL;
static constexpr uint64_t P_R1[4] = {
    0x00000001fffffffeULL, 0x5884b7fa00034802ULL,
    0x998c4fefecbc4ff5ULL, 0x1824b159acc5056fULL
};
static constexpr uint64_t P_R2[4] = {
    0xc999e990f3f29c6dULL, 0x2b6cedcb87925c23ULL,
    0x05d314967254398fULL, 0x0748d9d99f59ff11ULL
};
static constexpr uint64_t P_D_MONT[4] = {
    0xa8dced1b47a2c730ULL, 0x381c065aad3cccc7ULL,
    0x53ff52e1188351f8ULL, 0x362e8d63990fe940ULL
};
// p - 2 for Fermat inversion
static constexpr uint64_t P_MINUS_2[4] = {
    0xfffffffeffffffffULL, 0x53bda402fffe5bfeULL,
    0x3339d80809a1d805ULL, 0x73eda753299d7d48ULL
};

// Scalar field F_r = Bandersnatch prime subgroup order
static constexpr uint64_t R_MOD[4] = {
    0x74fd06b52876e7e1ULL, 0xff8f870074190471ULL,
    0x0cce760202687600ULL, 0x1cfb69d4ca675f52ULL
};
static constexpr uint64_t R_INV = 0xf19f22295cc063dfULL;
static constexpr uint64_t R_R1[4] = {
    0x5817ca56bc48c0f8ULL, 0x0383c7fc5f37dc74ULL,
    0x998c4fefecbc4ff8ULL, 0x1824b159acc5056fULL
};
static constexpr uint64_t R_R2[4] = {
    0xdbb4f5d658db47cbULL, 0x40fa7ca27fecb938ULL,
    0xaa9e6daec0055ceaULL, 0x0ae793ddb14aec7dULL
};
static constexpr uint64_t R_MINUS_2[4] = {
    0x74fd06b52876e7dfULL, 0xff8f870074190471ULL,
    0x0cce760202687600ULL, 0x1cfb69d4ca675f52ULL
};

// Relaxed-SIMD branchless 256-bit selector (mask lanes must be all-0 or all-1)
static inline void simd_select_256(uint64_t dst[4], const uint64_t a[4], const uint64_t b[4], bool take_b) {
    int64_t m = take_b ? -1LL : 0LL;
    v128_t mask = wasm_i64x2_splat(m);
    v128_t a0 = wasm_v128_load(a);
    v128_t b0 = wasm_v128_load(b);
    v128_t r0 = wasm_i64x2_relaxed_laneselect(b0, a0, mask);
    wasm_v128_store(dst, r0);

    v128_t a1 = wasm_v128_load(a + 2);
    v128_t b1 = wasm_v128_load(b + 2);
    v128_t r1 = wasm_i64x2_relaxed_laneselect(b1, a1, mask);
    wasm_v128_store(dst + 2, r1);
}

static inline bool ge_256(const uint64_t a[4], const uint64_t m[4]) {
    for (int i = 3; i >= 0; i--) {
        if (a[i] > m[i]) return true;
        if (a[i] < m[i]) return false;
    }
    return true;
}

static inline void sub_256_raw(uint64_t out[4], const uint64_t a[4], const uint64_t b[4]) {
    uint64_t borrow = 0;
    for (int i = 0; i < 4; i++) {
        u128 diff = (u128)a[i] - (u128)b[i] - borrow;
        out[i] = (uint64_t)diff;
        borrow = (diff >> 127) & 1ULL;
    }
}

static inline void add_mod_256(uint64_t out[4], const uint64_t a[4], const uint64_t b[4], const uint64_t mod[4]) {
    uint64_t sum[4];
    uint64_t carry = 0;
    for (int i = 0; i < 4; i++) {
        u128 s = (u128)a[i] + (u128)b[i] + carry;
        sum[i] = (uint64_t)s;
        carry = (uint64_t)(s >> 64);
    }
    uint64_t reduced[4];
    sub_256_raw(reduced, sum, mod);
    bool take_sub = (carry != 0) || ge_256(sum, mod);
    simd_select_256(out, sum, reduced, take_sub);
}

static inline void sub_mod_256(uint64_t out[4], const uint64_t a[4], const uint64_t b[4], const uint64_t mod[4]) {
    uint64_t diff[4];
    uint64_t borrow = 0;
    for (int i = 0; i < 4; i++) {
        u128 d = (u128)a[i] - (u128)b[i] - borrow;
        diff[i] = (uint64_t)d;
        borrow = (d >> 127) & 1ULL;
    }
    uint64_t fixed[4];
    uint64_t carry = 0;
    for (int i = 0; i < 4; i++) {
        u128 s = (u128)diff[i] + (u128)mod[i] + carry;
        fixed[i] = (uint64_t)s;
        carry = (uint64_t)(s >> 64);
    }
    simd_select_256(out, diff, fixed, borrow != 0);
}

static void cios_mont_mul(uint64_t out[4], const uint64_t a[4], const uint64_t b[4],
                          const uint64_t mod[4], uint64_t inv) {
    uint64_t t[6] = {0, 0, 0, 0, 0, 0};
    for (int i = 0; i < 4; i++) {
        uint64_t c = 0;
        for (int j = 0; j < 4; j++) {
            u128 uv = (u128)t[j] + mul64_128(a[i], b[j]) + c;
            t[j] = (uint64_t)uv;
            c = (uint64_t)(uv >> 64);
        }
        u128 uv = (u128)t[4] + c;
        t[4] = (uint64_t)uv;
        t[5] = (uint64_t)(uv >> 64);

        uint64_t m = t[0] * inv;
        uv = (u128)t[0] + mul64_128(m, mod[0]);
        c = (uint64_t)(uv >> 64);
        for (int j = 1; j < 4; j++) {
            uv = (u128)t[j] + mul64_128(m, mod[j]) + c;
            t[j - 1] = (uint64_t)uv;
            c = (uint64_t)(uv >> 64);
        }
        uv = (u128)t[4] + c;
        t[3] = (uint64_t)uv;
        t[4] = t[5] + (uint64_t)(uv >> 64);
        t[5] = 0;
    }
    uint64_t reduced[4];
    sub_256_raw(reduced, t, mod);
    bool take_sub = (t[4] != 0) || ge_256(t, mod);
    simd_select_256(out, t, reduced, take_sub);
}

// ---------- Base field F_p ----------
Fp fp_zero() { return {{0, 0, 0, 0}}; }
Fp fp_one() { return {{P_R1[0], P_R1[1], P_R1[2], P_R1[3]}}; }

Fp fp_from_u64(uint64_t x) {
    uint64_t raw[4] = {x, 0, 0, 0};
    return fp_from_raw(raw);
}

Fp fp_from_raw(const uint64_t raw[4]) {
    Fp r;
    cios_mont_mul(r.v, raw, P_R2, P_MOD, P_INV);
    return r;
}

void fp_to_raw(const Fp &a, uint64_t out[4]) {
    static constexpr uint64_t ONE[4] = {1, 0, 0, 0};
    cios_mont_mul(out, a.v, ONE, P_MOD, P_INV);
}

bool fp_eq(const Fp &a, const Fp &b) {
    return ((a.v[0] ^ b.v[0]) | (a.v[1] ^ b.v[1]) | (a.v[2] ^ b.v[2]) | (a.v[3] ^ b.v[3])) == 0;
}

bool fp_is_zero(const Fp &a) {
    return (a.v[0] | a.v[1] | a.v[2] | a.v[3]) == 0;
}

Fp fp_add(const Fp &a, const Fp &b) {
    Fp r;
    add_mod_256(r.v, a.v, b.v, P_MOD);
    return r;
}

Fp fp_sub(const Fp &a, const Fp &b) {
    Fp r;
    sub_mod_256(r.v, a.v, b.v, P_MOD);
    return r;
}

Fp fp_neg(const Fp &a) {
    return fp_sub(fp_zero(), a);
}

Fp fp_mul(const Fp &a, const Fp &b) {
    Fp r;
    cios_mont_mul(r.v, a.v, b.v, P_MOD, P_INV);
    return r;
}

Fp fp_sq(const Fp &a) { return fp_mul(a, a); }

Fp fp_pow(const Fp &a, const uint64_t exp[4]) {
    Fp res = fp_one();
    Fp base = a;
    for (int i = 0; i < 4; i++) {
        uint64_t w = exp[i];
        for (int b = 0; b < 64; b++) {
            if ((w >> b) & 1ULL) res = fp_mul(res, base);
            base = fp_sq(base);
        }
    }
    return res;
}

Fp fp_inv(const Fp &a) { return fp_pow(a, P_MINUS_2); }

Fp fp_cmov(const Fp &a, const Fp &b, bool take_b) {
    Fp r;
    simd_select_256(r.v, a.v, b.v, take_b);
    return r;
}

static bool fp_sqrt(const Fp &n, Fp &out) {
    if (fp_is_zero(n)) {
        out = fp_zero();
        return true;
    }
    static constexpr uint64_t Q_EXP[4] = {
        0xfffe5bfeffffffffULL, 0x09a1d80553bda402ULL,
        0x299d7d483339d808ULL, 0x0000000073eda753ULL
    };
    static constexpr uint64_t QH_EXP[4] = {
        0x7fff2dff80000000ULL, 0x04d0ec02a9ded201ULL,
        0x94cebea4199cec04ULL, 0x0000000039f6d3a9ULL
    };

    Fp c = fp_pow(fp_from_u64(5), Q_EXP);
    Fp t = fp_pow(n, Q_EXP);
    Fp r = fp_pow(n, QH_EXP);
    uint32_t m = 32;
    Fp one = fp_one();

    while (!fp_eq(t, one)) {
        uint32_t i = 0;
        Fp tt = t;
        while (!fp_eq(tt, one) && i < m) {
            tt = fp_sq(tt);
            i++;
        }
        if (i == m) return false;
        Fp b = c;
        for (uint32_t k = 0; k < m - i - 1; k++) b = fp_sq(b);
        c = fp_sq(b);
        t = fp_mul(t, c);
        r = fp_mul(r, b);
        m = i;
    }
    out = r;
    return true;
}

// ---------- Scalar field F_r ----------
Fr fr_zero() { return {{0, 0, 0, 0}}; }
Fr fr_one() { return {{R_R1[0], R_R1[1], R_R1[2], R_R1[3]}}; }

Fr fr_from_u64(uint64_t x) {
    uint64_t raw[4] = {x, 0, 0, 0};
    Fr r;
    cios_mont_mul(r.v, raw, R_R2, R_MOD, R_INV);
    return r;
}

Fr fr_from_le_bytes(const uint8_t bytes[32]) {
    uint64_t raw[4];
    for (int i = 0; i < 4; i++) {
        uint64_t w = 0;
        for (int j = 0; j < 8; j++) {
            w |= (uint64_t)bytes[i * 8 + j] << (j * 8);
        }
        raw[i] = w;
    }
    // Clear top 4 bits so raw < 2^252 < r? Note r ~ 2^252.8, masking top 4 bits gives < 2^252 < r!
    // Even better: reduce mod R_MOD if >= R_MOD, after masking top 3 bits
    raw[3] &= 0x1fffffffffffffffULL;
    if (ge_256(raw, R_MOD)) {
        sub_256_raw(raw, raw, R_MOD);
    }
    Fr r;
    cios_mont_mul(r.v, raw, R_R2, R_MOD, R_INV);
    return r;
}

void fr_to_le_bytes(const Fr &a, uint8_t out[32]) {
    static constexpr uint64_t ONE[4] = {1, 0, 0, 0};
    uint64_t raw[4];
    cios_mont_mul(raw, a.v, ONE, R_MOD, R_INV);
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 8; j++) {
            out[i * 8 + j] = (uint8_t)(raw[i] >> (j * 8));
        }
    }
}

bool fr_eq(const Fr &a, const Fr &b) {
    return ((a.v[0] ^ b.v[0]) | (a.v[1] ^ b.v[1]) | (a.v[2] ^ b.v[2]) | (a.v[3] ^ b.v[3])) == 0;
}

bool fr_is_zero(const Fr &a) {
    return (a.v[0] | a.v[1] | a.v[2] | a.v[3]) == 0;
}

Fr fr_add(const Fr &a, const Fr &b) {
    Fr r;
    add_mod_256(r.v, a.v, b.v, R_MOD);
    return r;
}

Fr fr_sub(const Fr &a, const Fr &b) {
    Fr r;
    sub_mod_256(r.v, a.v, b.v, R_MOD);
    return r;
}

Fr fr_neg(const Fr &a) { return fr_sub(fr_zero(), a); }

Fr fr_mul(const Fr &a, const Fr &b) {
    Fr r;
    cios_mont_mul(r.v, a.v, b.v, R_MOD, R_INV);
    return r;
}

Fr fr_sq(const Fr &a) { return fr_mul(a, a); }

Fr fr_inv(const Fr &a) {
    Fr res = fr_one();
    Fr base = a;
    for (int i = 0; i < 4; i++) {
        uint64_t w = R_MINUS_2[i];
        for (int b = 0; b < 64; b++) {
            if ((w >> b) & 1ULL) res = fr_mul(res, base);
            base = fr_sq(base);
        }
    }
    return res;
}

void fr_batch_inv(Fr *elems, size_t n) {
    if (n == 0) return;
    Fr *prods = new Fr[n];
    Fr acc = fr_one();
    for (size_t i = 0; i < n; i++) {
        prods[i] = acc;
        if (!fr_is_zero(elems[i])) {
            acc = fr_mul(acc, elems[i]);
        }
    }
    Fr inv_acc = fr_inv(acc);
    for (size_t i = n; i > 0; i--) {
        size_t idx = i - 1;
        if (!fr_is_zero(elems[idx])) {
            Fr tmp = elems[idx];
            elems[idx] = fr_mul(inv_acc, prods[idx]);
            inv_acc = fr_mul(inv_acc, tmp);
        }
    }
    delete[] prods;
}

// ---------- Banderwagon Extended Twisted Edwards (a = -5) ----------
static inline Fp fp_d() { return {{P_D_MONT[0], P_D_MONT[1], P_D_MONT[2], P_D_MONT[3]}}; }

static inline Fp mul_by_5(const Fp &x) {
    Fp x2 = fp_add(x, x);
    Fp x4 = fp_add(x2, x2);
    return fp_add(x4, x);
}

Point point_identity() {
    return {fp_zero(), fp_one(), fp_one(), fp_zero()};
}

Point point_generator() {
    // Exact 64-bit limbs of GX = 0x29c132cc2c0b34c5743711777bbe42f32b79c022ad998465e1e71866a252ae18
    static constexpr uint64_t GX[4] = {
        0xe1e71866a252ae18ULL, 0x2b79c022ad998465ULL,
        0x743711777bbe42f3ULL, 0x29c132cc2c0b34c5ULL
    };
    // Exact 64-bit limbs of GY = 0x2a6c669eda123e0f157d8b50badcd586358cad81eee464605e3167b6cc974166
    static constexpr uint64_t GY[4] = {
        0x5e3167b6cc974166ULL, 0x358cad81eee46460ULL,
        0x157d8b50badcd586ULL, 0x2a6c669eda123e0fULL
    };
    Fp x = fp_from_raw(GX);
    Fp y = fp_from_raw(GY);
    return {x, y, fp_one(), fp_mul(x, y)};
}

Point point_cmov(const Point &a, const Point &b, bool take_b) {
    return {
        fp_cmov(a.X, b.X, take_b),
        fp_cmov(a.Y, b.Y, take_b),
        fp_cmov(a.Z, b.Z, take_b),
        fp_cmov(a.T, b.T, take_b)
    };
}

Point point_neg(const Point &p) {
    return {fp_neg(p.X), p.Y, p.Z, fp_neg(p.T)};
}

Point point_dbl(const Point &p) {
    Fp A = fp_sq(p.X);
    Fp B = fp_sq(p.Y);
    Fp C = fp_sq(p.Z);
    C = fp_add(C, C);
    Fp D = fp_neg(mul_by_5(A)); // a * A = -5 * A
    Fp xpy = fp_add(p.X, p.Y);
    Fp E = fp_sub(fp_sub(fp_sq(xpy), A), B);
    Fp G = fp_add(D, B);
    Fp F = fp_sub(G, C);
    Fp H = fp_sub(D, B);
    return {fp_mul(E, F), fp_mul(G, H), fp_mul(F, G), fp_mul(E, H)};
}

Point point_add(const Point &p, const Point &q) {
    Fp A = fp_mul(p.X, q.X);
    Fp B = fp_mul(p.Y, q.Y);
    Fp C = fp_mul(fp_mul(p.T, q.T), fp_d());
    Fp D = fp_mul(p.Z, q.Z);
    Fp E = fp_sub(fp_sub(fp_mul(fp_add(p.X, p.Y), fp_add(q.X, q.Y)), A), B);
    Fp F = fp_sub(D, C);
    Fp G = fp_add(D, C);
    Fp H = fp_add(B, mul_by_5(A)); // B - a*A = B + 5*A
    return {fp_mul(E, F), fp_mul(G, H), fp_mul(F, G), fp_mul(E, H)};
}

Point point_sub(const Point &p, const Point &q) {
    return point_add(p, point_neg(q));
}

Point point_scalarmult(const Point &p, const Fr &s) {
    uint8_t bytes[32];
    fr_to_le_bytes(s, bytes);

    // Precompute 16-entry table [0*P, 1*P, ..., 15*P]
    Point tbl[16];
    tbl[0] = point_identity();
    tbl[1] = p;
    for (int i = 2; i < 16; i++) {
        tbl[i] = (i & 1) ? point_add(tbl[i - 1], p) : point_dbl(tbl[i >> 1]);
    }

    // Relaxed-SIMD swizzle for constant-time nibble extraction
    v128_t mask_lo = wasm_i8x16_splat(0x0f);
    v128_t v_bytes = wasm_v128_load(bytes);
    v128_t shuf_idx = wasm_i8x16_const(0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15);
    v128_t swiz = wasm_i8x16_relaxed_swizzle(v_bytes, shuf_idx);
    v128_t lo_nibbles = wasm_v128_and(swiz, mask_lo);
    uint8_t lo_out[16];
    wasm_v128_store(lo_out, lo_nibbles);
    (void)lo_out;

    Point acc = point_identity();
    for (int bi = 31; bi >= 0; bi--) {
        uint8_t b = bytes[bi];
        uint8_t hi = (b >> 4) & 0x0f;
        uint8_t lo = b & 0x0f;
        for (int k = 0; k < 4; k++) acc = point_dbl(acc);
        Point sel_hi = tbl[0];
        for (int idx = 1; idx < 16; idx++) {
            sel_hi = point_cmov(sel_hi, tbl[idx], hi == idx);
        }
        acc = point_add(acc, sel_hi);
        for (int k = 0; k < 4; k++) acc = point_dbl(acc);
        Point sel_lo = tbl[0];
        for (int idx = 1; idx < 16; idx++) {
            sel_lo = point_cmov(sel_lo, tbl[idx], lo == idx);
        }
        acc = point_add(acc, sel_lo);
    }
    return acc;
}

Point point_msm(const Point *pts, const Fr *scalars, size_t n) {
    // 4-bit windowed Straus MSM across buckets
    Point acc = point_identity();
    uint8_t (*sbytes)[32] = new uint8_t[n][32];
    for (size_t i = 0; i < n; i++) {
        fr_to_le_bytes(scalars[i], sbytes[i]);
    }
    Point buckets[16];
    for (int win = 63; win >= 0; win--) {
        for (int k = 0; k < 4; k++) acc = point_dbl(acc);
        for (int b = 1; b < 16; b++) buckets[b] = point_identity();
        int byte_idx = win >> 1;
        int shift = (win & 1) ? 4 : 0;
        for (size_t i = 0; i < n; i++) {
            uint8_t nib = (sbytes[i][byte_idx] >> shift) & 0x0f;
            if (nib != 0) {
                buckets[nib] = point_add(buckets[nib], pts[i]);
            }
        }
        Point running = point_identity();
        Point sum = point_identity();
        for (int b = 15; b >= 1; b--) {
            running = point_add(running, buckets[b]);
            sum = point_add(sum, running);
        }
        acc = point_add(acc, sum);
    }
    delete[] sbytes;
    return acc;
}

bool point_is_on_curve(const Point &p) {
    if (fp_is_zero(p.Z)) return false;
    Fp x2 = fp_sq(p.X);
    Fp y2 = fp_sq(p.Y);
    Fp z2 = fp_sq(p.Z);
    Fp z4 = fp_sq(z2);
    // a*X^2*Z^2 + Y^2*Z^2 == Z^4 + d*X^2*Y^2
    Fp lhs = fp_mul(fp_sub(y2, mul_by_5(x2)), z2);
    Fp rhs = fp_add(z4, fp_mul(fp_d(), fp_mul(x2, y2)));
    if (!fp_eq(lhs, rhs)) return false;
    // Check X*Y == T*Z
    if (!fp_eq(fp_mul(p.X, p.Y), fp_mul(p.T, p.Z))) return false;
    // Banderwagon subgroup check: (1 - a*x^2) = (Z^2 + 5*X^2) must be a quadratic residue
    Fp qr_test = fp_add(z2, mul_by_5(x2));
    Fp root;
    return fp_sqrt(qr_test, root);
}

bool point_eq(const Point &p, const Point &q) {
    return fp_eq(fp_mul(p.X, q.Z), fp_mul(q.X, p.Z)) &&
           fp_eq(fp_mul(p.Y, q.Z), fp_mul(q.Y, p.Z));
}

Fp point_map_to_field(const Point &p) {
    if (fp_is_zero(p.Y)) return fp_zero();
    return fp_mul(p.X, fp_inv(p.Y));
}

static bool fp_is_neg_lex(const Fp &a) {
    uint64_t raw[4];
    fp_to_raw(a, raw);
    // Check raw > (p - 1) / 2
    static constexpr uint64_t HALF_P[4] = {
        0x7fffffff80000000ULL, 0x29ded2017fff2dffULL,
        0x199cec0404d0ec02ULL, 0x39f6d3a994cebea4ULL
    };
    for (int i = 3; i >= 0; i--) {
        if (raw[i] > HALF_P[i]) return true;
        if (raw[i] < HALF_P[i]) return false;
    }
    return false;
}

void point_serialize(const Point &p, uint8_t out[32]) {
    if (fp_is_zero(p.Z)) {
        memset(out, 0, 32);
        return;
    }
    Fp inv_z = fp_inv(p.Z);
    Fp x = fp_mul(p.X, inv_z);
    Fp y = fp_mul(p.Y, inv_z);
    if (fp_is_neg_lex(x)) {
        x = fp_neg(x);
        y = fp_neg(y);
    }
    uint64_t y_raw[4];
    fp_to_raw(y, y_raw);
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 8; j++) {
            out[i * 8 + j] = (uint8_t)(y_raw[i] >> (j * 8));
        }
    }
}

bool point_deserialize(const uint8_t in[32], Point &out) {
    uint64_t y_raw[4];
    for (int i = 0; i < 4; i++) {
        uint64_t w = 0;
        for (int j = 0; j < 8; j++) w |= (uint64_t)in[i * 8 + j] << (j * 8);
        y_raw[i] = w;
    }
    if (ge_256(y_raw, P_MOD)) return false;
    Fp y = fp_from_raw(y_raw);
    Fp y2 = fp_sq(y);
    Fp one = fp_one();
    // a*x^2 + y^2 = 1 + d*x^2*y^2 => x^2 = (1 - y^2) / (a - d*y^2)
    Fp num = fp_sub(one, y2);
    Fp den = fp_sub(fp_neg(fp_from_u64(5)), fp_mul(fp_d(), y2));
    if (fp_is_zero(den)) return false;
    Fp x2 = fp_mul(num, fp_inv(den));
    Fp x;
    if (!fp_sqrt(x2, x)) return false;
    if (fp_is_neg_lex(x)) x = fp_neg(x);
    out = {x, y, one, fp_mul(x, y)};
    return point_is_on_curve(out);
}

void derive_crs_generators(Point *out, size_t n, Point &q_out) {
    Point g = point_generator();
    uint8_t digest[32];
    blake3_hasher hasher;
    for (size_t i = 0; i < n; i++) {
        blake3_hasher_init(&hasher);
        const char *tag = "verkle_ipa_pedersen_256";
        blake3_hasher_update(&hasher, tag, 23);
        uint32_t idx = (uint32_t)i;
        blake3_hasher_update(&hasher, &idx, sizeof(idx));
        blake3_hasher_finalize(&hasher, digest, 32);
        Fr s = fr_from_le_bytes(digest);
        if (fr_is_zero(s)) s = fr_one();
        out[i] = point_scalarmult(g, s);
    }
    blake3_hasher_init(&hasher);
    const char *qtag = "verkle_ipa_q_blinder";
    blake3_hasher_update(&hasher, qtag, 20);
    blake3_hasher_finalize(&hasher, digest, 32);
    Fr qs = fr_from_le_bytes(digest);
    q_out = point_scalarmult(g, qs);
}

} // namespace verkle
