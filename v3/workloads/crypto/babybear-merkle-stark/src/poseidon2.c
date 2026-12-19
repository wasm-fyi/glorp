#include "babybear.h"

#define EXTERNAL_ROUNDS 8u
#define INTERNAL_ROUNDS 13u

static uint32_t g_ext_rc[EXTERNAL_ROUNDS][POSEIDON2_WIDTH];
static uint32_t g_int_rc[INTERNAL_ROUNDS];
static uint32_t g_int_diag[POSEIDON2_WIDTH];

static uint64_t p2_splitmix(uint64_t *s) {
    *s += 0x9e3779b97f4a7c15ULL;
    uint64_t z = *s;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
    return z ^ (z >> 31);
}

void poseidon2_init(void) {
    uint64_t rng = 0x504F534549444F4EULL;
    for (uint32_t r = 0; r < EXTERNAL_ROUNDS; r++) {
        for (uint32_t i = 0; i < POSEIDON2_WIDTH; i++) {
            g_ext_rc[r][i] = (uint32_t)(p2_splitmix(&rng) % BABYBEAR_P);
        }
    }
    for (uint32_t r = 0; r < INTERNAL_ROUNDS; r++) {
        g_int_rc[r] = (uint32_t)(p2_splitmix(&rng) % BABYBEAR_P);
    }
    for (uint32_t i = 0; i < POSEIDON2_WIDTH; i++) {
        /* Distinct non-zero diagonal entries for Poseidon2 internal matrix M_I */
        g_int_diag[i] = 1u + (uint32_t)(1u << (i & 7u)) + i * 3u;
    }
}

/* BabyBear Poseidon2 S-box: x^7 mod p */
static inline uint32_t sbox7(uint32_t x) {
    uint32_t x2 = bb_mul(x, x);
    uint32_t x3 = bb_mul(x2, x);
    uint32_t x4 = bb_mul(x2, x2);
    return bb_mul(x3, x4);
}

/* 4x4 MDS circulant M_4 applied to a 4-element chunk */
static inline void mds4(uint32_t x[4]) {
    uint32_t t01 = bb_add(x[0], x[1]);
    uint32_t t23 = bb_add(x[2], x[3]);
    uint32_t t0123 = bb_add(t01, t23);
    uint32_t t01123 = bb_add(t0123, x[1]);
    uint32_t t01233 = bb_add(t0123, x[3]);
    x[3] = bb_add(t01233, bb_add(x[0], x[0]));
    x[1] = bb_add(t01123, bb_add(x[2], x[2]));
    x[0] = bb_add(t01123, t01);
    x[2] = bb_add(t01233, t23);
}

static void external_linear_layer(uint32_t s[POSEIDON2_WIDTH]) {
    for (uint32_t c = 0; c < POSEIDON2_WIDTH; c += 4) {
        mds4(&s[c]);
    }
    /* Vectorized 4-lane cross-chunk sum using relaxed-simd fp4_add_v128 */
    v128_t c0 = wasm_v128_load(&s[0]);
    v128_t c1 = wasm_v128_load(&s[4]);
    v128_t c2 = wasm_v128_load(&s[8]);
    v128_t c3 = wasm_v128_load(&s[12]);
    v128_t sum = fp4_add_v128(fp4_add_v128(c0, c1), fp4_add_v128(c2, c3));
    wasm_v128_store(&s[0], fp4_add_v128(c0, sum));
    wasm_v128_store(&s[4], fp4_add_v128(c1, sum));
    wasm_v128_store(&s[8], fp4_add_v128(c2, sum));
    wasm_v128_store(&s[12], fp4_add_v128(c3, sum));
}

static void internal_linear_layer(uint32_t s[POSEIDON2_WIDTH]) {
    uint32_t sum = 0u;
    for (uint32_t i = 0; i < POSEIDON2_WIDTH; i++) {
        sum = bb_add(sum, s[i]);
    }
    for (uint32_t i = 0; i < POSEIDON2_WIDTH; i++) {
        s[i] = bb_add(sum, bb_mul(s[i], g_int_diag[i]));
    }
}

void poseidon2_permute(uint32_t state[POSEIDON2_WIDTH]) {
    external_linear_layer(state);

    for (uint32_t r = 0; r < EXTERNAL_ROUNDS / 2u; r++) {
        for (uint32_t i = 0; i < POSEIDON2_WIDTH; i++) {
            state[i] = sbox7(bb_add(state[i], g_ext_rc[r][i]));
        }
        external_linear_layer(state);
    }

    for (uint32_t r = 0; r < INTERNAL_ROUNDS; r++) {
        state[0] = sbox7(bb_add(state[0], g_int_rc[r]));
        internal_linear_layer(state);
    }

    for (uint32_t r = EXTERNAL_ROUNDS / 2u; r < EXTERNAL_ROUNDS; r++) {
        for (uint32_t i = 0; i < POSEIDON2_WIDTH; i++) {
            state[i] = sbox7(bb_add(state[i], g_ext_rc[r][i]));
        }
        external_linear_layer(state);
    }
}

void poseidon2_hash_two_to_one(const uint32_t left[DIGEST_ELEMS],
                               const uint32_t right[DIGEST_ELEMS],
                               uint32_t out[DIGEST_ELEMS]) {
    uint32_t state[POSEIDON2_WIDTH];
    for (uint32_t i = 0; i < DIGEST_ELEMS; i++) {
        state[i] = left[i];
        state[DIGEST_ELEMS + i] = right[i];
    }
    poseidon2_permute(state);
    for (uint32_t i = 0; i < DIGEST_ELEMS; i++) {
        out[i] = state[i];
    }
}

void poseidon2_hash_leaf(const fp4_t *elem, uint32_t idx, uint32_t out[DIGEST_ELEMS]) {
    uint32_t state[POSEIDON2_WIDTH];
    for (uint32_t i = 0; i < 4; i++) state[i] = elem->c[i];
    state[4] = idx % BABYBEAR_P;
    state[5] = (idx * 7u + 13u) % BABYBEAR_P;
    for (uint32_t i = 6; i < POSEIDON2_WIDTH; i++) state[i] = 0u;
    poseidon2_permute(state);
    for (uint32_t i = 0; i < DIGEST_ELEMS; i++) {
        out[i] = state[i];
    }
}
