#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include <wasm_simd128.h>

/*
 * JH-512 (SHA-3 Finalist) 1024-bit bitsliced E8 bijective permutation.
 * Uses Wasm 3.0 relaxed-simd (i8x16.relaxed_swizzle, i32x4.relaxed_laneselect),
 * tail-call (__attribute__((musttail)) across the 42 rounds), and bulk-memory.
 */

typedef struct {
    v128_t x[8];
} jh_state_t;

/* 4-bit S-box S0 for R6 round constant schedule */
static const uint8_t jh_s0[16] = {
    9, 0, 4, 11, 13, 12, 3, 15, 1, 10, 2, 6, 7, 5, 8, 14
};

/* Initial 256-bit round constant (64 nibbles) */
static const uint8_t jh_rc0[64] = {
    0x6,0xa,0x0,0x9,0xe,0x6,0x6,0x7, 0xf,0x3,0xb,0xc,0xc,0x9,0x0,0x8,
    0xb,0x2,0xf,0xb,0x1,0x3,0x6,0x6, 0xe,0xa,0x9,0x5,0x7,0xd,0x3,0xe,
    0x3,0xa,0xd,0xe,0xc,0x1,0x7,0x5, 0x1,0x2,0x7,0x7,0x5,0x0,0x9,0x9,
    0xd,0xa,0x2,0xf,0x5,0x9,0x0,0xb, 0x0,0x6,0x6,0x7,0x3,0x2,0x2,0xa
};

static uint8_t rc_even_tbl[42][16] __attribute__((aligned(16)));
static uint8_t rc_odd_tbl[42][16] __attribute__((aligned(16)));
static uint8_t jh_h0[128] __attribute__((aligned(16)));
static int tables_ready = 0;

static inline void r6_step(uint8_t rc[64]) {
    uint8_t t[64];
    for (int i = 0; i < 64; i++) {
        t[i] = jh_s0[rc[i] & 0x0f];
    }
    for (int i = 0; i < 64; i += 2) {
        uint8_t a = t[i], b = t[i + 1];
        b ^= (uint8_t)(((a << 1) ^ (a >> 3) ^ ((a >> 2) & 2)) & 0x0f);
        a ^= (uint8_t)(((b << 1) ^ (b >> 3) ^ ((b >> 2) & 2)) & 0x0f);
        t[i] = a;
        t[i + 1] = b;
    }
    for (int i = 0; i < 64; i += 4) {
        uint8_t tmp = t[i + 2];
        t[i + 2] = t[i + 3];
        t[i + 3] = tmp;
    }
    for (int i = 0; i < 32; i++) {
        rc[2 * i] = t[i];
        rc[2 * i + 1] = t[i + 32];
    }
    for (int i = 32; i < 64; i += 2) {
        uint8_t tmp = rc[i];
        rc[i] = rc[i + 1];
        rc[i + 1] = tmp;
    }
}

/* Bitsliced 4-bit S-box layer on 128 parallel nibbles */
static inline void sbox_128(v128_t *p0, v128_t *p1, v128_t *p2, v128_t *p3, v128_t cc) {
    v128_t x0 = *p0, x1 = *p1, x2 = *p2, x3 = *p3;
    v128_t ones = wasm_i8x16_splat(-1);

    v128_t x01 = wasm_v128_and(x0, x1);
    v128_t x02 = wasm_v128_and(x0, x2);
    v128_t x03 = wasm_v128_and(x0, x3);
    v128_t x12 = wasm_v128_and(x1, x2);
    v128_t x13 = wasm_v128_and(x1, x3);
    v128_t x23 = wasm_v128_and(x2, x3);

    v128_t x012 = wasm_v128_and(x01, x2);
    v128_t x013 = wasm_v128_and(x01, x3);
    v128_t x023 = wasm_v128_and(x02, x3);
    v128_t x123 = wasm_v128_and(x12, x3);

    v128_t y0_0 = wasm_v128_xor(ones, wasm_v128_xor(x3, wasm_v128_xor(x2,
                  wasm_v128_xor(x13, wasm_v128_xor(x123, wasm_v128_xor(x0,
                  wasm_v128_xor(x02, wasm_v128_xor(x023, x012))))))));
    v128_t y1_0 = wasm_v128_xor(x2, wasm_v128_xor(x23, wasm_v128_xor(x1,
                  wasm_v128_xor(x02, x012))));
    v128_t y2_0 = wasm_v128_xor(x23, wasm_v128_xor(x12, wasm_v128_xor(x123,
                  wasm_v128_xor(x03, wasm_v128_xor(x02, wasm_v128_xor(x01, x012))))));
    v128_t y3_0 = wasm_v128_xor(ones, wasm_v128_xor(x3, wasm_v128_xor(x2,
                  wasm_v128_xor(x12, wasm_v128_xor(x123, wasm_v128_xor(x023,
                  wasm_v128_xor(x013, x012)))))));

    v128_t y0_1 = wasm_v128_xor(x3, wasm_v128_xor(x13, wasm_v128_xor(x123,
                  wasm_v128_xor(x0, wasm_v128_xor(x02, wasm_v128_xor(x023, x012))))));
    v128_t y1_1 = wasm_v128_xor(x3, wasm_v128_xor(x2, wasm_v128_xor(x23,
                  wasm_v128_xor(x1, wasm_v128_xor(x13, wasm_v128_xor(x123,
                  wasm_v128_xor(x0, x023)))))));
    v128_t y2_1 = wasm_v128_xor(ones, wasm_v128_xor(x3, wasm_v128_xor(x1,
                  wasm_v128_xor(x123, wasm_v128_xor(x03, wasm_v128_xor(x02,
                  wasm_v128_xor(x01, x012)))))));
    v128_t y3_1 = wasm_v128_xor(ones, wasm_v128_xor(x3, wasm_v128_xor(x2,
                  wasm_v128_xor(x13, wasm_v128_xor(x12, wasm_v128_xor(x023,
                  wasm_v128_xor(x013, x012)))))));

    *p0 = wasm_v128_bitselect(y0_1, y0_0, cc);
    *p1 = wasm_v128_bitselect(y1_1, y1_0, cc);
    *p2 = wasm_v128_bitselect(y2_1, y2_0, cc);
    *p3 = wasm_v128_bitselect(y3_1, y3_0, cc);
}

/*
 * Interleave 32-bit MSB-first halves (a, b) into 64-bit MSB-first packed bytes:
 * bit k of `a` -> even bit 2k, bit k of `b` -> odd bit 2k+1.
 */
static inline uint64_t interleave32_msb(uint32_t a, uint32_t b) {
    uint64_t x = (uint64_t)a;
    uint64_t y = (uint64_t)b;
    x = (x | (x << 16)) & 0x0000FFFF0000FFFFULL;
    x = (x | (x << 8))  & 0x00FF00FF00FF00FFULL;
    x = (x | (x << 4))  & 0x0F0F0F0F0F0F0F0FULL;
    x = (x | (x << 2))  & 0x3333333333333333ULL;
    x = (x | (x << 1))  & 0x5555555555555555ULL;

    y = (y | (y << 16)) & 0x0000FFFF0000FFFFULL;
    y = (y | (y << 8))  & 0x00FF00FF00FF00FFULL;
    y = (y | (y << 4))  & 0x0F0F0F0F0F0F0F0FULL;
    y = (y | (y << 2))  & 0x3333333333333333ULL;
    y = (y | (y << 1))  & 0x5555555555555555ULL;

    return __builtin_bswap64((x << 1) | y);
}

/* Mutual tail-recursive 42-round E8 permutation using Wasm 3.0 tail-call + relaxed-simd */
__attribute__((noinline))
static void jh_e8_round_b(jh_state_t *st, int round);

__attribute__((noinline))
static void jh_e8_round_step(jh_state_t *st, int round) {
    v128_t rc_ev = wasm_v128_load(rc_even_tbl[round]);
    v128_t rc_od = wasm_v128_load(rc_odd_tbl[round]);

    /* 1. S-box layer */
    sbox_128(&st->x[0], &st->x[2], &st->x[4], &st->x[6], rc_ev);
    sbox_128(&st->x[1], &st->x[3], &st->x[5], &st->x[7], rc_od);

    /* 2. Linear transformation L */
    st->x[1] = wasm_v128_xor(st->x[1], st->x[2]);
    st->x[3] = wasm_v128_xor(st->x[3], st->x[4]);
    st->x[5] = wasm_v128_xor(st->x[5], wasm_v128_xor(st->x[6], st->x[0]));
    st->x[7] = wasm_v128_xor(st->x[7], st->x[0]);

    st->x[0] = wasm_v128_xor(st->x[0], st->x[3]);
    st->x[2] = wasm_v128_xor(st->x[2], st->x[5]);
    st->x[4] = wasm_v128_xor(st->x[4], wasm_v128_xor(st->x[7], st->x[1]));
    st->x[6] = wasm_v128_xor(st->x[6], st->x[1]);

    /* 3. Permutation P8:
     *    pi_8: swap odd-indexed bits (0x55) between even and odd planes,
     *    then p'_8 + phi_8 using relaxed-simd byte swizzle + lane selection.
     */
    const v128_t mask_55 = wasm_i8x16_splat(0x55);
    const v128_t swiz_rev = wasm_i8x16_make(
        15, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0
    );

    for (int j = 0; j < 8; j += 2) {
        v128_t xe = st->x[j];
        v128_t xo = st->x[j + 1];
        v128_t diff = wasm_v128_and(wasm_v128_xor(xe, xo), mask_55);
        xe = wasm_v128_xor(xe, diff);
        xo = wasm_v128_xor(xo, diff);

        v128_t xe_r = wasm_i8x16_relaxed_swizzle(xe, swiz_rev);
        v128_t xo_r = wasm_i8x16_relaxed_swizzle(xo, swiz_rev);

        uint32_t xe0 = (uint32_t)wasm_i32x4_extract_lane(xe_r, 3);
        uint32_t xe1 = (uint32_t)wasm_i32x4_extract_lane(xe_r, 2);
        uint32_t xe2 = (uint32_t)wasm_i32x4_extract_lane(xe_r, 1);
        uint32_t xe3 = (uint32_t)wasm_i32x4_extract_lane(xe_r, 0);

        uint32_t xo0 = (uint32_t)wasm_i32x4_extract_lane(xo_r, 3);
        uint32_t xo1 = (uint32_t)wasm_i32x4_extract_lane(xo_r, 2);
        uint32_t xo2 = (uint32_t)wasm_i32x4_extract_lane(xo_r, 1);
        uint32_t xo3 = (uint32_t)wasm_i32x4_extract_lane(xo_r, 0);

        uint64_t n_xe_hi = interleave32_msb(xe0, xo0);
        uint64_t n_xo_lo = interleave32_msb(xe1, xo1);
        uint64_t n_xo_hi = interleave32_msb(xe2, xo2);
        uint64_t n_xe_lo = interleave32_msb(xe3, xo3);

        v128_t v_xe = wasm_i64x2_make((int64_t)n_xe_hi, (int64_t)n_xe_lo);
        v128_t v_xo = wasm_i64x2_make((int64_t)n_xo_hi, (int64_t)n_xo_lo);

        st->x[j]     = wasm_i32x4_relaxed_laneselect(v_xe, v_xo, wasm_i32x4_splat(-1));
        st->x[j + 1] = wasm_i32x4_relaxed_laneselect(v_xe, v_xo, wasm_i32x4_splat(0));
    }
}

__attribute__((noinline))
static void jh_e8_round_a(jh_state_t *st, int round) {
    if (round >= 42) {
        return;
    }
    jh_e8_round_step(st, round);
    __attribute__((musttail))
    return jh_e8_round_b(st, round + 1);
}

__attribute__((noinline))
static void jh_e8_round_b(jh_state_t *st, int round) {
    if (round >= 42) {
        return;
    }
    jh_e8_round_step(st, round);
    __attribute__((musttail))
    return jh_e8_round_a(st, round + 1);
}

static void jh_e8_permute(uint8_t state[128]) {
    jh_state_t st;
    for (int i = 0; i < 8; i++) {
        st.x[i] = wasm_v128_load(state + i * 16);
    }
    jh_e8_round_a(&st, 0);
    for (int i = 0; i < 8; i++) {
        wasm_v128_store(state + i * 16, st.x[i]);
    }
}

void jh512_c_init_tables(void) {
    if (tables_ready) {
        return;
    }
    uint8_t rc[64];
    memcpy(rc, jh_rc0, 64);

    for (int r = 0; r < 42; r++) {
        memset(rc_even_tbl[r], 0, 16);
        memset(rc_odd_tbl[r], 0, 16);
        for (int k = 0; k < 128; k++) {
            uint8_t b_ev = (uint8_t)((rc[(2 * k) >> 2] >> (3 - ((2 * k) & 3))) & 1);
            uint8_t b_od = (uint8_t)((rc[(2 * k + 1) >> 2] >> (3 - ((2 * k + 1) & 3))) & 1);
            if (b_ev) rc_even_tbl[r][k >> 3] |= (uint8_t)(1u << (7 - (k & 7)));
            if (b_od) rc_odd_tbl[r][k >> 3]  |= (uint8_t)(1u << (7 - (k & 7)));
        }
        r6_step(rc);
    }

    memset(jh_h0, 0, 128);
    jh_h0[0] = 0x02;
    jh_e8_permute(jh_h0);
    tables_ready = 1;
}

void jh512_c_get_h0(uint8_t out_state[128]) {
    jh512_c_init_tables();
    memcpy(out_state, jh_h0, 128);
}

void jh512_c_compress(uint8_t state[128], const uint8_t block[64]) {
    const v128_t mask_all = wasm_i32x4_splat(-1);
    const v128_t mask_none = wasm_i32x4_splat(0);

    for (int i = 0; i < 4; i++) {
        v128_t s = wasm_v128_load(state + i * 16);
        v128_t m = wasm_v128_load(block + i * 16);
        v128_t x = wasm_v128_xor(s, m);
        wasm_v128_store(state + i * 16, wasm_i32x4_relaxed_laneselect(x, s, mask_all));
    }

    jh_e8_permute(state);

    for (int i = 0; i < 4; i++) {
        v128_t s = wasm_v128_load(state + 64 + i * 16);
        v128_t m = wasm_v128_load(block + i * 16);
        v128_t x = wasm_v128_xor(s, m);
        wasm_v128_store(state + 64 + i * 16, wasm_i32x4_relaxed_laneselect(s, x, mask_none));
    }
}
