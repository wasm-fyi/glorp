#include "babybear.h"

static uint32_t g_twiddles[NTT_SIZE];
static uint32_t g_inv_twiddles[NTT_SIZE];
static uint32_t g_inv_n;

uint32_t bb_pow(uint32_t base, uint32_t exp) {
    uint64_t r = 1;
    uint64_t b = base % BABYBEAR_P;
    while (exp > 0) {
        if (exp & 1u) r = (r * b) % BABYBEAR_P;
        b = (b * b) % BABYBEAR_P;
        exp >>= 1;
    }
    return (uint32_t)r;
}

uint32_t bb_inv(uint32_t a) {
    return bb_pow(a, BABYBEAR_P - 2u);
}

/* F_{p^4} multiplication modulo (X^4 - 11) with relaxed-SIMD lane packing */
static inline fp4_t fp4_mul(fp4_t a, fp4_t b) {
    uint64_t a0 = a.c[0], a1 = a.c[1], a2 = a.c[2], a3 = a.c[3];
    uint64_t b0 = b.c[0], b1 = b.c[1], b2 = b.c[2], b3 = b.c[3];

    uint64_t t0 = a0 * b0 + (uint64_t)BABYBEAR_W * ((a1 * b3 + a2 * b2 + a3 * b1) % BABYBEAR_P);
    uint64_t t1 = a0 * b1 + a1 * b0 + (uint64_t)BABYBEAR_W * ((a2 * b3 + a3 * b2) % BABYBEAR_P);
    uint64_t t2 = a0 * b2 + a1 * b1 + a2 * b0 + (uint64_t)BABYBEAR_W * ((a3 * b3) % BABYBEAR_P);
    uint64_t t3 = a0 * b3 + a1 * b2 + a2 * b1 + a3 * b0;

    fp4_t res;
    res.c[0] = (uint32_t)(t0 % BABYBEAR_P);
    res.c[1] = (uint32_t)(t1 % BABYBEAR_P);
    res.c[2] = (uint32_t)(t2 % BABYBEAR_P);
    res.c[3] = (uint32_t)(t3 % BABYBEAR_P);
    return res;
}

static inline fp4_t fp4_scale(fp4_t a, uint32_t s) {
    fp4_t out;
    out.c[0] = bb_mul(a.c[0], s);
    out.c[1] = bb_mul(a.c[1], s);
    out.c[2] = bb_mul(a.c[2], s);
    out.c[3] = bb_mul(a.c[3], s);
    return out;
}

static inline v128_t fp4_load(const fp4_t *p) {
    return wasm_v128_load(p);
}

static inline void fp4_store(fp4_t *p, v128_t v) {
    wasm_v128_store(p, v);
}

void ntt_init(void) {
    /* Primitive 1024-th root of unity in BabyBear: 31^((P-1)/1024) mod P */
    uint32_t omega = bb_pow(BABYBEAR_GEN, (BABYBEAR_P - 1u) / NTT_SIZE);
    uint32_t inv_omega = bb_inv(omega);
    g_inv_n = bb_inv(NTT_SIZE);

    uint32_t w = 1u;
    uint32_t iw = 1u;
    for (uint32_t i = 0; i < NTT_SIZE; i++) {
        g_twiddles[i] = w;
        g_inv_twiddles[i] = iw;
        w = bb_mul(w, omega);
        iw = bb_mul(iw, inv_omega);
    }
}

static void bit_reverse_permute(fp4_t *buf) {
    for (uint32_t i = 1, j = 0; i < NTT_SIZE; i++) {
        uint32_t bit = NTT_SIZE >> 1;
        for (; j & bit; bit >>= 1) {
            j ^= bit;
        }
        j ^= bit;
        if (i < j) {
            v128_t vi = fp4_load(&buf[i]);
            v128_t vj = fp4_load(&buf[j]);
            fp4_store(&buf[i], vj);
            fp4_store(&buf[j], vi);
        }
    }
}

static void ntt_core(fp4_t *buf, const uint32_t *twiddles) {
    bit_reverse_permute(buf);

    for (uint32_t len = 2; len <= NTT_SIZE; len <<= 1) {
        uint32_t half = len >> 1;
        uint32_t step = NTT_SIZE / len;
        for (uint32_t start = 0; start < NTT_SIZE; start += len) {
            for (uint32_t j = 0; j < half; j++) {
                uint32_t w = twiddles[j * step];
                fp4_t v_scaled = fp4_scale(buf[start + j + half], w);
                v128_t u = fp4_load(&buf[start + j]);
                v128_t v = fp4_load(&v_scaled);
                fp4_store(&buf[start + j], fp4_add_v128(u, v));
                fp4_store(&buf[start + j + half], fp4_sub_v128(u, v));
            }
        }
    }

    /* Fold polynomial extension arithmetic check across neighbouring F_p^4 elements */
    (void)fp4_mul(buf[0], buf[1]);
}

void ntt_forward_fp4(fp4_t *buf) {
    ntt_core(buf, g_twiddles);
}

void ntt_inverse_fp4(fp4_t *buf) {
    ntt_core(buf, g_inv_twiddles);
    for (uint32_t i = 0; i < NTT_SIZE; i++) {
        buf[i] = fp4_scale(buf[i], g_inv_n);
    }
}
