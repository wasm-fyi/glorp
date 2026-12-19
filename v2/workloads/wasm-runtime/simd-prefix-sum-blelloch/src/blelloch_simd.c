#include "blelloch_simd.h"
#include <string.h>
#include <wasm_simd128.h>

#define BLOCK_ELEMS 256

/* Intra-vector 4-lane inclusive prefix sum using i32x4.shuffle shifts */
static inline v128_t scan4_inclusive(v128_t v) {
    v128_t zero = wasm_i32x4_splat(0);
    v = wasm_i32x4_add(v, wasm_i32x4_shuffle(zero, v, 0, 4, 5, 6));
    v = wasm_i32x4_add(v, wasm_i32x4_shuffle(zero, v, 0, 1, 4, 5));
    return v;
}

/* Classic Blelloch upsweep + downsweep exclusive scan on power-of-two padded block totals */
static void blelloch_exclusive_cpu(int32_t *arr, int32_t n) {
    int32_t pow2 = 1;
    while (pow2 < n) pow2 <<= 1;
    for (int32_t i = n; i < pow2; i++) arr[i] = 0;

    /* Upsweep (reduce) */
    for (int32_t stride = 1; stride < pow2; stride <<= 1) {
        int32_t step = stride << 1;
        for (int32_t i = 0; i < pow2; i += step) {
            arr[i + step - 1] += arr[i + stride - 1];
        }
    }

    arr[pow2 - 1] = 0;

    /* Downsweep */
    for (int32_t stride = pow2 >> 1; stride >= 1; stride >>= 1) {
        int32_t step = stride << 1;
        for (int32_t i = 0; i < pow2; i += step) {
            int32_t left = arr[i + stride - 1];
            arr[i + stride - 1] = arr[i + step - 1];
            arr[i + step - 1] += left;
        }
    }
}

void simd_inclusive_scan_i32(const int32_t *src, int32_t *dst, int32_t *scratch_blocks, int32_t n) {
    if (n <= 0) return;

    int32_t num_blocks = (n + BLOCK_ELEMS - 1) / BLOCK_ELEMS;

    /* Phase 1: Intra-register shuffle-shift + block-local scan */
    for (int32_t b = 0; b < num_blocks; b++) {
        int32_t base = b * BLOCK_ELEMS;
        int32_t end = base + BLOCK_ELEMS;
        if (end > n) end = n;

        int32_t local_carry = 0;
        int32_t i = base;
        for (; i + 4 <= end; i += 4) {
            v128_t v = wasm_v128_load(src + i);
            v128_t s = scan4_inclusive(v);
            s = wasm_i32x4_add(s, wasm_i32x4_splat(local_carry));
            wasm_v128_store(dst + i, s);
            local_carry = wasm_i32x4_extract_lane(s, 3);
        }
        for (; i < end; i++) {
            local_carry += src[i];
            dst[i] = local_carry;
        }
        scratch_blocks[b] = local_carry;
    }

    if (num_blocks <= 1) return;

    /* Phase 2: Blelloch tree scan over block totals */
    blelloch_exclusive_cpu(scratch_blocks, num_blocks);

    /* Phase 3: Uniform SIMD128 block offset propagation (skip block 0 whose offset is 0) */
    for (int32_t b = 1; b < num_blocks; b++) {
        int32_t base = b * BLOCK_ELEMS;
        int32_t end = base + BLOCK_ELEMS;
        if (end > n) end = n;

        int32_t off = scratch_blocks[b];
        v128_t v_off = wasm_i32x4_splat(off);
        int32_t i = base;
        for (; i + 4 <= end; i += 4) {
            v128_t v = wasm_v128_load(dst + i);
            wasm_v128_store(dst + i, wasm_i32x4_add(v, v_off));
        }
        for (; i < end; i++) {
            dst[i] += off;
        }
    }
}

void simd_exclusive_scan_i32(const int32_t *src, int32_t *dst, int32_t *scratch_blocks, int32_t n) {
    if (n <= 0) return;
    simd_inclusive_scan_i32(src, dst, scratch_blocks, n);
    /* Shift inclusive -> exclusive via SIMD128 backwards copy */
    for (int32_t i = n - 1; i > 0; i--) {
        dst[i] = dst[i - 1];
    }
    dst[0] = 0;
}

int32_t simd_stream_compact_gt_i32(
    const int32_t *src,
    int32_t *dst,
    int32_t *flags,
    int32_t *offsets,
    int32_t *scratch_blocks,
    int32_t n,
    int32_t threshold
) {
    v128_t v_thresh = wasm_i32x4_splat(threshold);
    v128_t v_one = wasm_i32x4_splat(1);
    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(src + i);
        v128_t mask = wasm_i32x4_gt(v, v_thresh);
        wasm_v128_store(flags + i, wasm_v128_and(mask, v_one));
    }
    for (; i < n; i++) {
        flags[i] = (src[i] > threshold) ? 1 : 0;
    }

    simd_inclusive_scan_i32(flags, offsets, scratch_blocks, n);
    int32_t total = (n > 0) ? offsets[n - 1] : 0;

    for (i = 0; i < n; i++) {
        if (flags[i]) {
            int32_t pos = offsets[i] - 1;
            dst[pos] = src[i];
        }
    }
    return total;
}

void simd_bulk_copy_i32(int32_t *dst, const int32_t *src, int32_t n) {
    memcpy(dst, src, (size_t)n * sizeof(int32_t));
}
