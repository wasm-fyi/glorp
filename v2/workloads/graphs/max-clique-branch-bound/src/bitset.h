#ifndef MAX_CLIQUE_BITSET_H
#define MAX_CLIQUE_BITSET_H

#include <stdint.h>
#include <stdbool.h>
#include <wasm_simd128.h>

#define MAX_VERTS 192
#define BS_WORDS 3  /* 3 * 64 = 192 bits; pad to 4 for 2 x v128_t */
#define BS_VEC_WORDS 4

typedef struct __attribute__((aligned(16))) {
    uint64_t w[BS_VEC_WORDS];
} Bitset;

static inline void bs_zero(Bitset *b) {
    v128_t z = wasm_i64x2_splat(0);
    wasm_v128_store(&b->w[0], z);
    wasm_v128_store(&b->w[2], z);
}

static inline void bs_copy(Bitset *dst, const Bitset *src) {
    v128_t v0 = wasm_v128_load(&src->w[0]);
    v128_t v1 = wasm_v128_load(&src->w[2]);
    wasm_v128_store(&dst->w[0], v0);
    wasm_v128_store(&dst->w[2], v1);
}

static inline void bs_set(Bitset *b, uint32_t idx) {
    b->w[idx >> 6] |= (1ULL << (idx & 63u));
}

static inline void bs_clear(Bitset *b, uint32_t idx) {
    b->w[idx >> 6] &= ~(1ULL << (idx & 63u));
}

static inline bool bs_test(const Bitset *b, uint32_t idx) {
    return ((b->w[idx >> 6] >> (idx & 63u)) & 1ULL) != 0;
}

static inline void bs_and(Bitset *dst, const Bitset *a, const Bitset *b) {
    v128_t a0 = wasm_v128_load(&a->w[0]);
    v128_t b0 = wasm_v128_load(&b->w[0]);
    v128_t a1 = wasm_v128_load(&a->w[2]);
    v128_t b1 = wasm_v128_load(&b->w[2]);
    wasm_v128_store(&dst->w[0], wasm_v128_and(a0, b0));
    wasm_v128_store(&dst->w[2], wasm_v128_and(a1, b1));
}

static inline void bs_andnot(Bitset *dst, const Bitset *a, const Bitset *b) {
    v128_t a0 = wasm_v128_load(&a->w[0]);
    v128_t b0 = wasm_v128_load(&b->w[0]);
    v128_t a1 = wasm_v128_load(&a->w[2]);
    v128_t b1 = wasm_v128_load(&b->w[2]);
    wasm_v128_store(&dst->w[0], wasm_v128_andnot(a0, b0));
    wasm_v128_store(&dst->w[2], wasm_v128_andnot(a1, b1));
}

static inline bool bs_intersects(const Bitset *a, const Bitset *b) {
    v128_t a0 = wasm_v128_load(&a->w[0]);
    v128_t b0 = wasm_v128_load(&b->w[0]);
    v128_t a1 = wasm_v128_load(&a->w[2]);
    v128_t b1 = wasm_v128_load(&b->w[2]);
    v128_t c = wasm_v128_or(wasm_v128_and(a0, b0), wasm_v128_and(a1, b1));
    return wasm_v128_any_true(c) != 0;
}

static inline bool bs_empty(const Bitset *a) {
    v128_t a0 = wasm_v128_load(&a->w[0]);
    v128_t a1 = wasm_v128_load(&a->w[2]);
    return wasm_v128_any_true(wasm_v128_or(a0, a1)) == 0;
}

static inline uint32_t bs_popcount(const Bitset *a) {
    return (uint32_t)(__builtin_popcountll(a->w[0]) +
                      __builtin_popcountll(a->w[1]) +
                      __builtin_popcountll(a->w[2]));
}

/* Return first set bit index, or -1 if empty */
static inline int32_t bs_first_set(const Bitset *a) {
    for (uint32_t k = 0; k < BS_WORDS; k++) {
        uint64_t word = a->w[k];
        if (word != 0) {
            return (int32_t)((k << 6) + (uint32_t)__builtin_ctzll(word));
        }
    }
    return -1;
}

/* Count common bits in (a & b) and record single intersection bit if count == 1 */
static inline uint32_t bs_intersect_count_single(const Bitset *a, const Bitset *b, int32_t *out_single) {
    Bitset tmp;
    bs_and(&tmp, a, b);
    uint32_t cnt = bs_popcount(&tmp);
    if (cnt == 1) {
        *out_single = bs_first_set(&tmp);
    }
    return cnt;
}

#endif /* MAX_CLIQUE_BITSET_H */
