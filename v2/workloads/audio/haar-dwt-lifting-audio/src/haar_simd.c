#include "haar_simd.h"
#include <wasm_simd128.h>

/* Sign-extend 16-bit PCM samples into 32-bit lifting buffer using SIMD128 */
void haar_unpack_i16_to_i32(const int16_t *src, int32_t *dst, int count) {
    int i = 0;
    for (; i + 8 <= count; i += 8) {
        v128_t v16 = wasm_v128_load(src + i);
        v128_t lo = wasm_i32x4_extend_low_i16x8(v16);
        v128_t hi = wasm_i32x4_extend_high_i16x8(v16);
        wasm_v128_store(dst + i, lo);
        wasm_v128_store(dst + i + 4, hi);
    }
    for (; i < count; i++) {
        dst[i] = (int32_t)src[i];
    }
}

/*
 * In-place integer-reversible Haar lifting step:
 *   Split:   s[i] = x[2*i], d[i] = x[2*i + 1]
 *   Predict: d[i] = d[i] - s[i]
 *   Update:  s[i] = s[i] + (d[i] >> 1)
 * Places [s[0..half_n-1] | d[0..half_n-1]] back in buf[0..2*half_n-1].
 */
void haar_lift_fwd_level(int32_t *buf, int32_t *scratch_odd, int half_n) {
    int i = 0;
    int32_t *s_dst = buf;
    int32_t *d_dst = scratch_odd;

    /* Split even/odd via SIMD128 8->4+4 shuffle */
    for (; i + 4 <= half_n; i += 4) {
        v128_t a = wasm_v128_load(buf + 2 * i);
        v128_t b = wasm_v128_load(buf + 2 * i + 4);
        v128_t even = wasm_i32x4_shuffle(a, b, 0, 2, 4, 6);
        v128_t odd  = wasm_i32x4_shuffle(a, b, 1, 3, 5, 7);

        /* Predict: d = odd - even */
        v128_t d = wasm_i32x4_sub(odd, even);
        /* Update: s = even + (d >> 1) */
        v128_t s = wasm_i32x4_add(even, wasm_i32x4_shr(d, 1));

        wasm_v128_store(s_dst + i, s);
        wasm_v128_store(d_dst + i, d);
    }
    for (; i < half_n; i++) {
        int32_t e = buf[2 * i];
        int32_t o = buf[2 * i + 1];
        int32_t d = o - e;
        int32_t s = e + (d >> 1);
        s_dst[i] = s;
        d_dst[i] = d;
    }

    /* Pack detail coefficients into upper half of buf */
    for (i = 0; i + 4 <= half_n; i += 4) {
        wasm_v128_store(buf + half_n + i, wasm_v128_load(d_dst + i));
    }
    for (; i < half_n; i++) {
        buf[half_n + i] = d_dst[i];
    }
}

/*
 * Inverse integer-reversible Haar lifting step:
 *   even = s - (d >> 1)
 *   odd  = even + d
 * Interleaves back into buf[0..2*half_n-1].
 */
void haar_lift_inv_level(int32_t *buf, int32_t *scratch_odd, int half_n) {
    int i = 0;
    for (; i + 4 <= half_n; i += 4) {
        wasm_v128_store(scratch_odd + i, wasm_v128_load(buf + half_n + i));
    }
    for (; i < half_n; i++) {
        scratch_odd[i] = buf[half_n + i];
    }

    /* Unpack from end to start so in-place writes never clobber unread s[0..half_n-1] */
    i = half_n;
    while (i >= 4) {
        i -= 4;
        v128_t s = wasm_v128_load(buf + i);
        v128_t d = wasm_v128_load(scratch_odd + i);
        v128_t even = wasm_i32x4_sub(s, wasm_i32x4_shr(d, 1));
        v128_t odd  = wasm_i32x4_add(even, d);
        v128_t lo = wasm_i32x4_shuffle(even, odd, 0, 4, 1, 5);
        v128_t hi = wasm_i32x4_shuffle(even, odd, 2, 6, 3, 7);
        wasm_v128_store(buf + 2 * i, lo);
        wasm_v128_store(buf + 2 * i + 4, hi);
    }
    while (i > 0) {
        i -= 1;
        int32_t s = buf[i];
        int32_t d = scratch_odd[i];
        int32_t e = s - (d >> 1);
        int32_t o = e + d;
        buf[2 * i] = e;
        buf[2 * i + 1] = o;
    }
}
