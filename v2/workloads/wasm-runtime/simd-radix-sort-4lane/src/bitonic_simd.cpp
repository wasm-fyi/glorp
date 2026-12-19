#include "bitonic_simd.hpp"

static inline v128_t bitonic_clean4_asc(v128_t x) {
    v128_t p2 = wasm_i32x4_shuffle(x, x, 2, 3, 0, 1);
    v128_t lo2 = wasm_i32x4_min(x, p2);
    v128_t hi2 = wasm_i32x4_max(x, p2);
    x = wasm_i32x4_shuffle(lo2, hi2, 0, 1, 6, 7);

    v128_t p1 = wasm_i32x4_shuffle(x, x, 1, 0, 3, 2);
    v128_t lo1 = wasm_i32x4_min(x, p1);
    v128_t hi1 = wasm_i32x4_max(x, p1);
    return wasm_i32x4_shuffle(lo1, hi1, 0, 4, 2, 6);
}

v128_t simd_sort4_i32x4(v128_t v) {
    /* Step 1: sort pairs [0,1] ascending, [2,3] descending -> bitonic */
    v128_t p1 = wasm_i32x4_shuffle(v, v, 1, 0, 3, 2);
    v128_t mn1 = wasm_i32x4_min(v, p1);
    v128_t mx1 = wasm_i32x4_max(v, p1);
    v = wasm_i32x4_shuffle(mn1, mx1, 0, 4, 6, 2);

    /* Step 2 & 3: clean 4-element bitonic sequence ascending */
    return bitonic_clean4_asc(v);
}

/* Merge two sorted ascending 4-lane vectors `a` and `b` into `[out_lo, out_hi]` */
void simd_bitonic_merge_sorted4(v128_t a, v128_t b, v128_t *out_lo, v128_t *out_hi) {
    v128_t b_rev = wasm_i32x4_shuffle(b, b, 3, 2, 1, 0);
    v128_t mn = wasm_i32x4_min(a, b_rev);
    v128_t mx = wasm_i32x4_max(a, b_rev);
    *out_lo = bitonic_clean4_asc(mn);
    *out_hi = bitonic_clean4_asc(mx);
}

/* Merge two sorted ascending runs `a[0..k-1]` and `b[0..k-1]` (k multiple of 4) via 4-lane blocks */
static void bitonic_merge_block(int32_t *buf, size_t half_k) {
    /* Pairwise compare-exchange across mirror halves: i vs (2*half_k - 1 - i) */
    for (size_t i = 0; i < half_k; i += 4) {
        size_t j = 2 * half_k - i - 4;
        v128_t va = wasm_v128_load(buf + i);
        v128_t vb = wasm_v128_load(buf + j);
        v128_t vb_rev = wasm_i32x4_shuffle(vb, vb, 3, 2, 1, 0);
        v128_t mn = wasm_i32x4_min(va, vb_rev);
        v128_t mx = wasm_i32x4_max(va, vb_rev);
        v128_t mx_rev = wasm_i32x4_shuffle(mx, mx, 3, 2, 1, 0);
        wasm_v128_store(buf + i, mn);
        wasm_v128_store(buf + j, mx_rev);
    }

    /* Bitonic clean step on each half at strides >= 4, then intra-register stride 2 & 1 */
    for (size_t half = 0; half < 2; half++) {
        int32_t *sub = buf + half * half_k;
        for (size_t stride = half_k >> 1; stride >= 4; stride >>= 1) {
            for (size_t base = 0; base < half_k; base += stride * 2) {
                for (size_t k = 0; k < stride; k += 4) {
                    v128_t va = wasm_v128_load(sub + base + k);
                    v128_t vb = wasm_v128_load(sub + base + k + stride);
                    wasm_v128_store(sub + base + k, wasm_i32x4_min(va, vb));
                    wasm_v128_store(sub + base + k + stride, wasm_i32x4_max(va, vb));
                }
            }
        }
        for (size_t i = 0; i < half_k; i += 4) {
            v128_t v = wasm_v128_load(sub + i);
            wasm_v128_store(sub + i, bitonic_clean4_asc(v));
        }
    }
}

void simd_bitonic_sort_tile16(int32_t *arr) {
    v128_t v0 = simd_sort4_i32x4(wasm_v128_load(arr + 0));
    v128_t v1 = simd_sort4_i32x4(wasm_v128_load(arr + 4));
    v128_t v2 = simd_sort4_i32x4(wasm_v128_load(arr + 8));
    v128_t v3 = simd_sort4_i32x4(wasm_v128_load(arr + 12));

    simd_bitonic_merge_sorted4(v0, v1, &v0, &v1);
    simd_bitonic_merge_sorted4(v2, v3, &v2, &v3);

    wasm_v128_store(arr + 0, v0);
    wasm_v128_store(arr + 4, v1);
    wasm_v128_store(arr + 8, v2);
    wasm_v128_store(arr + 12, v3);

    bitonic_merge_block(arr, 8);
}

void simd_bitonic_sort_array(int32_t *arr, size_t n) {
    /* Assumes n is a multiple of 16 and power of 2 >= 16 */
    for (size_t i = 0; i < n; i += 16) {
        simd_bitonic_sort_tile16(arr + i);
    }
    for (size_t half = 16; half < n; half <<= 1) {
        size_t step = half << 1;
        for (size_t base = 0; base < n; base += step) {
            bitonic_merge_block(arr + base, half);
        }
    }
}
