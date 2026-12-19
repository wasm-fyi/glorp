#include "fe_simd.h"
#include <wasm_simd128.h>

#define M52 ((1ULL << 52) - 1ULL)
#define M48 ((1ULL << 48) - 1ULL)
#define R_SECP 0x1000003d1ULL
#define R52_SECP 0x1000003d10ULL

typedef unsigned __int128 u128;

static inline u128 mul64(uint64_t a, uint64_t b) {
    uint64_t a0 = (uint32_t)a, a1 = a >> 32;
    uint64_t b0 = (uint32_t)b, b1 = b >> 32;
    uint64_t p00 = a0 * b0;
    uint64_t p01 = a0 * b1;
    uint64_t p10 = a1 * b0;
    uint64_t p11 = a1 * b1;
    u128 mid = (u128)(p00 >> 32) + (p01 & 0xffffffffULL) + (p10 & 0xffffffffULL);
    uint64_t lo = (p00 & 0xffffffffULL) | ((uint64_t)mid << 32);
    uint64_t hi = p11 + (p01 >> 32) + (p10 >> 32) + (uint64_t)(mid >> 32);
    return ((u128)hi << 64) | lo;
}

void fe_5x52_mul(uint64_t *r, const uint64_t *a, const uint64_t *b) {
    u128 d0 = mul64(a[0], b[0]);
    u128 d1 = mul64(a[0], b[1]) + mul64(a[1], b[0]);
    u128 d2 = mul64(a[0], b[2]) + mul64(a[1], b[1]) + mul64(a[2], b[0]);
    u128 d3 = mul64(a[0], b[3]) + mul64(a[1], b[2]) + mul64(a[2], b[1]) + mul64(a[3], b[0]);
    u128 d4 = mul64(a[0], b[4]) + mul64(a[1], b[3]) + mul64(a[2], b[2]) + mul64(a[3], b[1]) + mul64(a[4], b[0]);

    u128 u5 = mul64(a[1], b[4]) + mul64(a[2], b[3]) + mul64(a[3], b[2]) + mul64(a[4], b[1]);
    u128 u6 = mul64(a[2], b[4]) + mul64(a[3], b[3]) + mul64(a[4], b[2]);
    u128 u7 = mul64(a[3], b[4]) + mul64(a[4], b[3]);
    u128 u8 = mul64(a[4], b[4]);

    d0 += mul64((uint64_t)(u5 & M52), R52_SECP);
    d1 += mul64((uint64_t)(u5 >> 52), R52_SECP);
    d1 += mul64((uint64_t)(u6 & M52), R52_SECP);
    d2 += mul64((uint64_t)(u6 >> 52), R52_SECP);
    d2 += mul64((uint64_t)(u7 & M52), R52_SECP);
    d3 += mul64((uint64_t)(u7 >> 52), R52_SECP);
    d3 += mul64((uint64_t)(u8 & M52), R52_SECP);
    d4 += mul64((uint64_t)(u8 >> 52), R52_SECP);

    uint64_t t0 = (uint64_t)(d0 & M52); d1 += (d0 >> 52);
    uint64_t t1 = (uint64_t)(d1 & M52); d2 += (d1 >> 52);
    uint64_t t2 = (uint64_t)(d2 & M52); d3 += (d2 >> 52);
    uint64_t t3 = (uint64_t)(d3 & M52); d4 += (d3 >> 52);
    uint64_t t4 = (uint64_t)(d4 & M48);
    uint64_t top = (uint64_t)(d4 >> 48);

    u128 f0 = (u128)t0 + mul64(top, R_SECP);
    t0 = (uint64_t)(f0 & M52);
    uint64_t f1 = t1 + (uint64_t)(f0 >> 52);
    t1 = f1 & M52;
    t2 += (f1 >> 52);

    r[0] = t0;
    r[1] = t1;
    r[2] = t2;
    r[3] = t3;
    r[4] = t4;
}

void fe_5x52_sqr(uint64_t *r, const uint64_t *a) {
    fe_5x52_mul(r, a, a);
}

void simd_xor32(uint8_t *out, const uint8_t *a, const uint8_t *b) {
    v128_t va0 = wasm_v128_load(a);
    v128_t va1 = wasm_v128_load(a + 16);
    v128_t vb0 = wasm_v128_load(b);
    v128_t vb1 = wasm_v128_load(b + 16);
    wasm_v128_store(out, wasm_v128_xor(va0, vb0));
    wasm_v128_store(out + 16, wasm_v128_xor(va1, vb1));
}

void simd_cmov64(uint64_t *dst, const uint64_t *src, uint32_t flag, uint32_t count) {
    int64_t m = -(int64_t)(flag & 1U);
    v128_t mask = wasm_i64x2_splat(m);
    uint32_t i = 0;
    for (; i + 2 <= count; i += 2) {
        v128_t vd = wasm_v128_load(dst + i);
        v128_t vs = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, wasm_v128_xor(vd, wasm_v128_and(mask, wasm_v128_xor(vd, vs))));
    }
    for (; i < count; i++) {
        dst[i] ^= (uint64_t)m & (dst[i] ^ src[i]);
    }
}

void mul_256x256_512(uint64_t *out8, const uint64_t *a4, const uint64_t *b4) {
    for (int i = 0; i < 8; i++) out8[i] = 0;
    for (int i = 0; i < 4; i++) {
        u128 carry = 0;
        for (int j = 0; j < 4; j++) {
            u128 p = mul64(a4[i], b4[j]) + out8[i + j] + carry;
            out8[i + j] = (uint64_t)p;
            carry = p >> 64;
        }
        out8[i + 4] = (uint64_t)carry;
    }
}

static const uint64_t SECP_N[4] = {
    0xBFD25E8CD0364141ULL, 0xBAAEDCE6AF48A03BULL,
    0xFFFFFFFFFFFFFFFEULL, 0xFFFFFFFFFFFFFFFFULL
};
static const uint64_t GLV_G1[4] = {
    0xe893209a45dbb031ULL, 0x3daa8a1471e8ca7fULL,
    0xe86c90e49284eb15ULL, 0x3086d221a7d46bcdULL
};
static const uint64_t GLV_G2[4] = {
    0x1571b4ae8ac47f71ULL, 0x221208ac9df506c6ULL,
    0x6f547fa90abfe4c4ULL, 0xe4437ed6010e8828ULL
};
static const uint64_t GLV_A1[2] = { 0xe86c90e49284eb15ULL, 0x3086d221a7d46bcdULL };
static const uint64_t GLV_ABS_B1[2] = { 0x6f547fa90abfe4c3ULL, 0xe4437ed6010e8828ULL };
static const uint64_t GLV_A2[3] = { 0x57c1108d9d44cfd8ULL, 0x14ca50f7a8e2f3f6ULL, 1ULL };

static void sc_mod_n_sub(uint64_t *r, const uint64_t *a, const uint64_t *b) {
    u128 br = 0;
    for (int i = 0; i < 4; i++) {
        u128 d = (u128)a[i] - b[i] - br;
        r[i] = (uint64_t)d;
        br = (d >> 127) & 1;
    }
    if (br) {
        u128 c = 0;
        for (int i = 0; i < 4; i++) {
            u128 s = (u128)r[i] + SECP_N[i] + c;
            r[i] = (uint64_t)s;
            c = s >> 64;
        }
    }
}

static void sc_mul_n_shift384(uint64_t *c_out, const uint64_t *k4, const uint64_t *g4) {
    uint64_t p[8];
    mul_256x256_512(p, k4, g4);
    u128 sum5 = (u128)p[5] + (1ULL << 63);
    u128 carry = sum5 >> 64;
    u128 s6 = (u128)p[6] + carry;
    c_out[0] = (uint64_t)s6;
    c_out[1] = p[7] + (uint64_t)(s6 >> 64);
}

static void mul_128x192_256_mod(uint64_t *out4, const uint64_t *c2, const uint64_t *v3, int v_len) {
    uint64_t acc[5] = {0, 0, 0, 0, 0};
    for (int i = 0; i < 2; i++) {
        u128 carry = 0;
        for (int j = 0; j < v_len; j++) {
            u128 p = mul64(c2[i], v3[j]) + acc[i + j] + carry;
            acc[i + j] = (uint64_t)p;
            carry = p >> 64;
        }
        acc[i + v_len] += (uint64_t)carry;
    }
    for (int i = 0; i < 4; i++) out4[i] = acc[i];
    for (int step = 0; step < 2; step++) {
        uint32_t gte = (acc[4] != 0);
        if (!gte) {
            for (int i = 3; i >= 0; i--) {
                if (out4[i] > SECP_N[i]) { gte = 1; break; }
                if (out4[i] < SECP_N[i]) { break; }
                if (i == 0) gte = 1;
            }
        }
        if (!gte) break;
        u128 br = 0;
        for (int i = 0; i < 4; i++) {
            u128 d = (u128)out4[i] - SECP_N[i] - br;
            out4[i] = (uint64_t)d;
            br = (d >> 127) & 1;
        }
        if (acc[4] > 0) acc[4] -= (uint64_t)br;
    }
}

GlvSplitRes sc_glv_split_c(const uint64_t *k4) {
    uint64_t c1[2], c2[2];
    sc_mul_n_shift384(c1, k4, GLV_G1);
    sc_mul_n_shift384(c2, k4, GLV_G2);

    uint64_t t1[4], t2[4], k1[4], k2[4];
    mul_128x192_256_mod(t1, c1, GLV_A1, 2);
    mul_128x192_256_mod(t2, c2, GLV_A2, 3);
    sc_mod_n_sub(k1, k4, t1);
    sc_mod_n_sub(k1, k1, t2);

    mul_128x192_256_mod(t1, c1, GLV_ABS_B1, 2);
    mul_128x192_256_mod(t2, c2, GLV_A1, 2);
    sc_mod_n_sub(k2, t1, t2);

    GlvSplitRes res;
    res.neg1 = (k1[2] != 0 || k1[3] != 0) ? 1U : 0U;
    if (res.neg1) {
        uint64_t zero[4] = {0, 0, 0, 0};
        sc_mod_n_sub(k1, zero, k1);
    }
    res.neg2 = (k2[2] != 0 || k2[3] != 0) ? 1U : 0U;
    if (res.neg2) {
        uint64_t zero[4] = {0, 0, 0, 0};
        sc_mod_n_sub(k2, zero, k2);
    }
    res.k1_lo = k1[0];
    res.k1_hi = k1[1];
    res.k2_lo = k2[0];
    res.k2_hi = k2[1];
    return res;
}
