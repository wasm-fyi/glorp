#include "radix_sort.hpp"
#include "bitonic_simd.hpp"
#include <string.h>
#include <wasm_simd128.h>

/* Expand signed 16-bit keys to 32-bit using Wasm sign-ext SIMD instructions */
void signext_unpack_i16_to_i32_simd(const int16_t *src, int32_t *dst, size_t n) {
    size_t i = 0;
    for (; i + 8 <= n; i += 8) {
        v128_t v16 = wasm_v128_load(src + i);
        v128_t lo = wasm_i32x4_extend_low_i16x8(v16);
        v128_t hi = wasm_i32x4_extend_high_i16x8(v16);
        wasm_v128_store(dst + i + 0, lo);
        wasm_v128_store(dst + i + 4, hi);
    }
    for (; i < n; i++) {
        dst[i] = (int32_t)src[i];
    }
}

static inline void xor_sign_bit_simd(int32_t *arr, size_t n) {
    v128_t msb = wasm_i32x4_splat((int32_t)0x80000000u);
    size_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t v = wasm_v128_load(arr + i);
        wasm_v128_store(arr + i, wasm_v128_xor(v, msb));
    }
    for (; i < n; i++) {
        arr[i] = (int32_t)((uint32_t)arr[i] ^ 0x80000000u);
    }
}

/*
 * Hybrid 4-bit (16-bucket) LSD radix sort with cache-blocked histogramming,
 * sign-bit flip for signed int32 ordering, and SIMD128 bitonic fast-path for small N.
 */
void radix_sort_4bit_lsd_i32(int32_t *arr, int32_t *scratch, size_t n) {
    if (n <= 1) return;
    if (n <= 64 && (n & (n - 1)) == 0 && n >= 16) {
        simd_bitonic_sort_array(arr, n);
        return;
    }

    xor_sign_bit_simd(arr, n);

    uint32_t *src = (uint32_t *)arr;
    uint32_t *dst = (uint32_t *)scratch;

    for (int shift = 0; shift < 32; shift += 4) {
        uint32_t counts[16];
        memset(counts, 0, sizeof(counts));

        for (size_t i = 0; i < n; i++) {
            uint32_t digit = (src[i] >> shift) & 0xFu;
            counts[digit]++;
        }

        /* Skip pass if all keys share the same 4-bit nibble */
        uint32_t max_c = 0;
        for (int b = 0; b < 16; b++) {
            if (counts[b] > max_c) max_c = counts[b];
        }
        if (max_c == n) continue;

        uint32_t offsets[16];
        uint32_t sum = 0;
        for (int b = 0; b < 16; b++) {
            offsets[b] = sum;
            sum += counts[b];
        }

        for (size_t i = 0; i < n; i++) {
            uint32_t v = src[i];
            uint32_t d = (v >> shift) & 0xFu;
            dst[offsets[d]++] = v;
        }

        /* Swap src/dst pointers */
        uint32_t *tmp = src;
        src = dst;
        dst = tmp;
    }

    if (src != (uint32_t *)arr) {
        memcpy(arr, src, n * sizeof(int32_t));
    }

    xor_sign_bit_simd(arr, n);
}
