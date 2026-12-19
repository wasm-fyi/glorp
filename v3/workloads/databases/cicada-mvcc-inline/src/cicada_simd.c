#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Vectorized batch validation for Cicada read-set timestamps (4 entries per step).
 * Each entry has:
 *   expected_wts[i], observed_wts[i], status[i] (2 = COMMITTED)
 * Returns 1 if all `n` entries still match expected_wts and status == 2, else 0.
 * Uses Wasm 3.0 relaxed-SIMD laneselect strictly over all-0/all-1 comparison masks.
 */
int32_t cicada_validate_fast4_simd(
    const uint32_t *expected_wts_lo,
    const uint32_t *observed_wts_lo,
    const uint32_t *status,
    int32_t n) {
    v128_t v_comm = wasm_i32x4_splat(2);
    v128_t v_zero = wasm_i32x4_splat(0);
    v128_t v_one = wasm_i32x4_splat(1);
    v128_t acc_bad = wasm_i32x4_splat(0);

    int32_t i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t ve = wasm_v128_load(&expected_wts_lo[i]);
        v128_t vo = wasm_v128_load(&observed_wts_lo[i]);
        v128_t vs = wasm_v128_load(&status[i]);

        v128_t eq_w = wasm_i32x4_eq(ve, vo);
        v128_t eq_s = wasm_i32x4_eq(vs, v_comm);
        v128_t both_ok = wasm_v128_and(eq_w, eq_s);
        v128_t bad_lane = wasm_i32x4_relaxed_laneselect(v_zero, v_one, both_ok);
        acc_bad = wasm_i32x4_add(acc_bad, bad_lane);
    }

    int32_t bad = wasm_i32x4_extract_lane(acc_bad, 0) +
                  wasm_i32x4_extract_lane(acc_bad, 1) +
                  wasm_i32x4_extract_lane(acc_bad, 2) +
                  wasm_i32x4_extract_lane(acc_bad, 3);
    for (; i < n; i++) {
        if (expected_wts_lo[i] != observed_wts_lo[i] || status[i] != 2u) {
            bad++;
        }
    }
    return bad == 0 ? 1 : 0;
}

/*
 * Relaxed-SIMD digest over committed tuple payload bytes (16-byte chunks).
 * Uses swizzle (indices strictly masked 0..15) and i7x16 dot-product (weights 1..61).
 */
uint32_t cicada_state_digest_simd(const uint8_t *buf, int32_t len) {
    const v128_t lut = wasm_i8x16_const(3, 7, 11, 19, 23, 31, 37, 43, 53, 59, 67, 73, 79, 89, 97, 107);
    const v128_t wt = wasm_i8x16_const(1, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 53, 61);
    const v128_t mask0f = wasm_i8x16_splat(0x0F);
    v128_t acc = wasm_i32x4_splat(0x2468ACE1);

    int32_t i = 0;
    for (; i + 16 <= len; i += 16) {
        v128_t v = wasm_v128_load(&buf[i]);
        v128_t lo = wasm_v128_and(v, mask0f);
        v128_t hi = wasm_v128_and(wasm_u8x16_shr(v, 4), mask0f);
        v128_t s = wasm_i8x16_add(wasm_i8x16_relaxed_swizzle(lut, lo),
                                  wasm_i8x16_relaxed_swizzle(lut, hi));
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(s, wt, acc);
    }

    uint32_t h = (uint32_t)wasm_i32x4_extract_lane(acc, 0) +
                 (uint32_t)wasm_i32x4_extract_lane(acc, 1) * 3u +
                 (uint32_t)wasm_i32x4_extract_lane(acc, 2) * 7u +
                 (uint32_t)wasm_i32x4_extract_lane(acc, 3) * 13u;
    for (; i < len; i++) {
        h = h * 16777619u ^ (uint32_t)buf[i];
    }
    return h;
}
