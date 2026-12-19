#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

#define XXH_INLINE_ALL
#include "xxhash.h"

/*
 * Tail-recursive Savitzky-Golay convolution and Wasm 3.0 relaxed-SIMD
 * peak-signature hashing helper.
 */
static uint64_t sg_convolve_tail(const double *sig, const double *kern,
                                 int half, int n, int idx, double *out,
                                 uint64_t acc) {
    if (idx >= n - half) {
        return acc;
    }
    double sum = 0.0;
    const int win = 2 * half + 1;
    for (int k = 0; k < win; k++) {
        sum += kern[k] * sig[idx - half + k];
    }
    out[idx] = sum;
    int64_t q = (int64_t)(sum * 1e6);
    acc = (acc ^ (uint64_t)q) * 1099511628211ULL;
    __attribute__((musttail))
    return sg_convolve_tail(sig, kern, half, n, idx + 1, out, acc);
}

uint64_t sg_convolve_c(const double *sig, int n, const double *kern, int half, double *out) {
    for (int i = 0; i < half; i++) {
        out[i] = sig[i];
        out[n - 1 - i] = sig[n - 1 - i];
    }
    return sg_convolve_tail(sig, kern, half, n, half, out, 14695981039346656037ULL);
}

uint64_t sg_relaxed_hash_bytes(const uint8_t *buf, int len, uint64_t seed) {
    const v128_t perm = wasm_i8x16_const(7, 2, 14, 5, 11, 0, 9, 15, 3, 12, 6, 1, 13, 8, 4, 10);
    const v128_t wt = wasm_i8x16_const(11, 29, 43, 67, 17, 37, 59, 89, 19, 41, 71, 103, 23, 53, 83, 113);
    const v128_t sel = wasm_i32x4_const(-1, 0, -1, 0);
    v128_t acc = wasm_i32x4_const(0x243F6A88, (int32_t)0x85A308D3u, 0x13198A2E, 0x03707344);

    int i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(buf + i);
        v128_t sw = wasm_i8x16_relaxed_swizzle(v, perm);
        v128_t dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(sw, wt, acc);
        acc = wasm_i32x4_relaxed_laneselect(dot, wasm_i32x4_add(acc, sw), sel);
    }

    uint64_t l0 = (uint32_t)wasm_i32x4_extract_lane(acc, 0);
    uint64_t l1 = (uint32_t)wasm_i32x4_extract_lane(acc, 1);
    uint64_t l2 = (uint32_t)wasm_i32x4_extract_lane(acc, 2);
    uint64_t l3 = (uint32_t)wasm_i32x4_extract_lane(acc, 3);
    uint64_t xxh = XXH64(buf, (size_t)len, seed);
    return xxh ^ (l0 | (l1 << 32)) ^ ((l2 << 13) | (l3 >> 19));
}
