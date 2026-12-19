#include <wasm_simd128.h>
#include <stdint.h>

void simd_scale_i64(const int64_t *src, int64_t *dst, int32_t n, int64_t factor) {
    v128_t vf = wasm_i64x2_splat(factor);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t v = wasm_v128_load(src + i);
        wasm_v128_store(dst + i, wasm_i64x2_mul(v, vf));
    }
    if (i < n) {
        dst[i] = src[i] * factor;
    }
}

void simd_shift_i64(int64_t *arr, int32_t n, int64_t offset) {
    v128_t vo = wasm_i64x2_splat(offset);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t v = wasm_v128_load(arr + i);
        wasm_v128_store(arr + i, wasm_i64x2_add(v, vo));
    }
    if (i < n) {
        arr[i] += offset;
    }
}

int64_t simd_sum_abs_i64(const int64_t *arr, int32_t n) {
    v128_t zero = wasm_i64x2_splat(0);
    v128_t acc = zero;
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t v = wasm_v128_load(arr + i);
        v128_t neg = wasm_i64x2_sub(zero, v);
        v128_t mask = wasm_i64x2_lt(v, zero);
        v128_t absv = wasm_v128_bitselect(neg, v, mask);
        acc = wasm_i64x2_add(acc, absv);
    }
    int64_t s = wasm_i64x2_extract_lane(acc, 0) + wasm_i64x2_extract_lane(acc, 1);
    if (i < n) {
        s += (arr[i] < 0) ? -arr[i] : arr[i];
    }
    return s;
}

int64_t simd_max_abs_i64(const int64_t *arr, int32_t n) {
    int64_t mx = 0;
    v128_t zero = wasm_i64x2_splat(0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t v = wasm_v128_load(arr + i);
        v128_t neg = wasm_i64x2_sub(zero, v);
        v128_t mask = wasm_i64x2_lt(v, zero);
        v128_t absv = wasm_v128_bitselect(neg, v, mask);
        int64_t a0 = wasm_i64x2_extract_lane(absv, 0);
        int64_t a1 = wasm_i64x2_extract_lane(absv, 1);
        if (a0 > mx) mx = a0;
        if (a1 > mx) mx = a1;
    }
    if (i < n) {
        int64_t a = arr[i] < 0 ? -arr[i] : arr[i];
        if (a > mx) mx = a;
    }
    return mx;
}
