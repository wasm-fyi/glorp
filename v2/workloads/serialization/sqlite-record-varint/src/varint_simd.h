#ifndef VARINT_SIMD_H
#define VARINT_SIMD_H

#include <stdint.h>
#include <stddef.h>
#include <wasm_simd128.h>

/* Vectorized column scan: counts rows where col_a >= min_a and computes checksum mix */
static inline uint64_t sqlite_simd_scan_cols(
    const int32_t *col_a,
    const int64_t *col_b,
    int32_t count,
    int32_t min_a,
    int32_t *out_matches
) {
    v128_t v_min = wasm_i32x4_splat(min_a);
    v128_t v_cnt = wasm_i32x4_splat(0);
    v128_t v_sum = wasm_i64x2_splat(0);
    v128_t v_ones = wasm_i32x4_splat(1);

    int32_t i = 0;
    for (; i + 4 <= count; i += 4) {
        v128_t va = wasm_v128_load(&col_a[i]);
        v128_t mask = wasm_i32x4_ge(va, v_min);
        v_cnt = wasm_i32x4_add(v_cnt, wasm_v128_and(mask, v_ones));

        v128_t vb0 = wasm_v128_load(&col_b[i]);
        v128_t vb1 = wasm_v128_load(&col_b[i + 2]);
        v128_t m_lo = wasm_i64x2_extend_low_i32x4(mask);
        v128_t m_hi = wasm_i64x2_extend_high_i32x4(mask);
        v_sum = wasm_i64x2_add(v_sum, wasm_v128_and(vb0, m_lo));
        v_sum = wasm_i64x2_add(v_sum, wasm_v128_and(vb1, m_hi));
    }

    int32_t matches =
        wasm_i32x4_extract_lane(v_cnt, 0) +
        wasm_i32x4_extract_lane(v_cnt, 1) +
        wasm_i32x4_extract_lane(v_cnt, 2) +
        wasm_i32x4_extract_lane(v_cnt, 3);
    int64_t sum =
        wasm_i64x2_extract_lane(v_sum, 0) +
        wasm_i64x2_extract_lane(v_sum, 1);

    for (; i < count; i++) {
        if (col_a[i] >= min_a) {
            matches++;
            sum += col_b[i];
        }
    }
    *out_matches = matches;
    return (uint64_t)sum;
}

/* Vectorized high-bit check over 16 bytes for fast varint/ASCII detection */
static inline uint32_t sqlite_simd_highbit_mask16(const uint8_t *p) {
    v128_t v = wasm_v128_load(p);
    return (uint32_t)wasm_i8x16_bitmask(v);
}

/* Vectorized 16-byte FNV-like lane fold over serialized page bytes */
static inline uint64_t sqlite_simd_page_digest(const uint8_t *buf, int32_t len) {
    v128_t acc = wasm_i64x2_splat(0x9e3779b97f4a7c15ULL);
    v128_t mul = wasm_i64x2_splat(0xbf58476d1ce4e5b9ULL);
    int32_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t chunk = wasm_v128_load(&buf[i]);
        acc = wasm_v128_xor(acc, chunk);
        acc = wasm_i64x2_add(acc, wasm_i64x2_shl(acc, 13));
        acc = wasm_v128_xor(acc, wasm_u64x2_shr(acc, 7));
        acc = wasm_i64x2_add(acc, mul);
    }
    uint64_t h = (uint64_t)wasm_i64x2_extract_lane(acc, 0) ^
                 ((uint64_t)wasm_i64x2_extract_lane(acc, 1) * 1099511628211ULL);
    for (; i < len; i++) {
        h = (h ^ (uint64_t)buf[i]) * 1099511628211ULL;
    }
    return h;
}

#endif
