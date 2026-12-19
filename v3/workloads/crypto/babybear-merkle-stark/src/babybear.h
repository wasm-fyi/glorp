#ifndef BABYBEAR_H
#define BABYBEAR_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

/* BabyBear prime p = 2^31 - 2^27 + 1 = 0x78000001 */
#define BABYBEAR_P      2013265921u
#define BABYBEAR_W      11u
#define BABYBEAR_GEN    31u
#define NTT_SIZE        1024u
#define NTT_LOG2        10u
#define POSEIDON2_WIDTH 16u
#define DIGEST_ELEMS    8u

typedef struct {
    uint32_t c[4];
} fp4_t;

static inline uint32_t bb_add(uint32_t a, uint32_t b) {
    uint32_t s = a + b;
    return (s >= BABYBEAR_P) ? (s - BABYBEAR_P) : s;
}

static inline uint32_t bb_sub(uint32_t a, uint32_t b) {
    return (a >= b) ? (a - b) : (a + BABYBEAR_P - b);
}

static inline uint32_t bb_mul(uint32_t a, uint32_t b) {
    return (uint32_t)(((uint64_t)a * (uint64_t)b) % BABYBEAR_P);
}

/* Relaxed-SIMD vectorized BabyBear F_p^4 add/sub using i32x4.relaxed_laneselect */
static inline v128_t fp4_add_v128(v128_t a, v128_t b) {
    const v128_t vp = wasm_i32x4_splat((int32_t)BABYBEAR_P);
    v128_t s = wasm_i32x4_add(a, b);
    v128_t d = wasm_i32x4_sub(s, vp);
    v128_t mask = wasm_i32x4_shr(d, 31);
    return wasm_i32x4_relaxed_laneselect(s, d, mask);
}

static inline v128_t fp4_sub_v128(v128_t a, v128_t b) {
    const v128_t vp = wasm_i32x4_splat((int32_t)BABYBEAR_P);
    v128_t d = wasm_i32x4_sub(a, b);
    v128_t dp = wasm_i32x4_add(d, vp);
    v128_t mask = wasm_i32x4_shr(d, 31);
    return wasm_i32x4_relaxed_laneselect(dp, d, mask);
}

uint32_t bb_pow(uint32_t base, uint32_t exp);
uint32_t bb_inv(uint32_t a);

void ntt_init(void);
void ntt_forward_fp4(fp4_t *buf);
void ntt_inverse_fp4(fp4_t *buf);

void poseidon2_init(void);
void poseidon2_permute(uint32_t state[POSEIDON2_WIDTH]);
void poseidon2_hash_two_to_one(const uint32_t left[DIGEST_ELEMS],
                               const uint32_t right[DIGEST_ELEMS],
                               uint32_t out[DIGEST_ELEMS]);
void poseidon2_hash_leaf(const fp4_t *elem, uint32_t idx, uint32_t out[DIGEST_ELEMS]);

void stark_exn_reset(void);
int32_t stark_verify_root_exn(const uint32_t *computed_ptr,
                              const uint32_t *expected_ptr,
                              int32_t leaf_idx,
                              int32_t depth);
int32_t stark_exn_fault_digest(void);

#endif /* BABYBEAR_H */
