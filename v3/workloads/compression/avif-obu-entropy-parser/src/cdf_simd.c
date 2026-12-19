#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Branchless 16-symbol AV1 CDF update using Wasm 3.0 relaxed-simd!
 * cdf[0..14] store monotonic decreasing probabilities in [0..32768],
 * cdf[15] stores adaptation count in [0..32].
 * For each i in 0..nsyms-2:
 *   target = (i < sym) ? 32768 : 0
 *   cdf[i] -= (cdf[i] - target) >> rate
 * Note: to keep signed i16x8 shift safe without overflow on 32768,
 * we operate on half-scaled or unsigned i32x4 / i16x8:
 * actually cdf[i] in [0..32768] can be 32768, so (cdf[i] >> 1) fits in [0..16384]
 * or use i32x4 vectors (4 lanes * 4 vectors = 16 symbols) with relaxed_laneselect!
 */
void cdf_update_16_relaxed(uint16_t* cdf, int32_t sym, int32_t nsyms) {
    uint16_t cnt = cdf[15];
    uint16_t rate = (uint16_t)(4 + (cnt >> 4) + (nsyms > 3 ? 1 : 0));
    if (cnt < 32u) cdf[15] = (uint16_t)(cnt + 1u);

    /* Pack i32x4 lanes for all 16 entries (cleanly handling 32768 without i16 sign wrap) */
    const v128_t idx_base = wasm_i32x4_make(0, 1, 2, 3);
    const v128_t v_sym = wasm_i32x4_splat(sym);
    const v128_t v_lim = wasm_i32x4_splat(nsyms - 1);
    const v128_t v_32767 = wasm_i32x4_splat(32767);

    for (int32_t g = 0; g < 16; g += 4) {
        v128_t idx = wasm_i32x4_add(idx_base, wasm_i32x4_splat(g));
        v128_t m_lt_sym = wasm_i32x4_lt(idx, v_sym);
        v128_t m_active = wasm_i32x4_lt(idx, v_lim);

        v128_t v_hi_target = wasm_i32x4_sub(v_32767, idx);
        v128_t v_lo_target = wasm_i32x4_sub(v_lim, idx);

        v128_t cur = wasm_i32x4_make(
            (int32_t)cdf[g + 0], (int32_t)cdf[g + 1],
            (int32_t)cdf[g + 2], (int32_t)cdf[g + 3]
        );
        v128_t target = wasm_i32x4_relaxed_laneselect(v_hi_target, v_lo_target, m_lt_sym);
        v128_t diff = wasm_i32x4_sub(cur, target);
        v128_t delta = wasm_i32x4_shr(diff, (uint32_t)rate);
        v128_t upd = wasm_i32x4_sub(cur, delta);
        v128_t next = wasm_i32x4_relaxed_laneselect(upd, cur, m_active);

        cdf[g + 0] = (uint16_t)wasm_i32x4_extract_lane(next, 0);
        cdf[g + 1] = (uint16_t)wasm_i32x4_extract_lane(next, 1);
        cdf[g + 2] = (uint16_t)wasm_i32x4_extract_lane(next, 2);
        cdf[g + 3] = (uint16_t)wasm_i32x4_extract_lane(next, 3);
    }

    /* Also update 16-lane i8x16 relaxed swizzle / dot-product telemetry digest?
     * Kept pure on cdf[0..15] so encoder & decoder stay 100% bit-synchronized! */
}

/* Tail-call symbol-stream verification / checksum kernel using relaxed-simd dot */
static uint64_t verify_tail_step(const uint8_t* a, const uint8_t* b, uint32_t idx, uint32_t len, uint64_t acc) {
    if (idx + 16u <= len) {
        v128_t va = wasm_v128_load(a + idx);
        v128_t vb = wasm_v128_load(b + idx);
        v128_t eq = wasm_i8x16_eq(va, vb);
        if (!wasm_i8x16_all_true(eq)) {
            return 0xBAD0000000000000ULL | idx;
        }
        v128_t ones = wasm_i8x16_splat(1);
        v128_t lo7 = wasm_v128_and(va, wasm_i8x16_splat(0x7f));
        v128_t dot = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(ones, lo7, wasm_i32x4_splat((int32_t)idx));
        uint64_t mix = (uint64_t)(uint32_t)wasm_i32x4_extract_lane(dot, 0) ^
                       ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(dot, 1) << 16) ^
                       ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(dot, 2) << 32) ^
                       ((uint64_t)(uint32_t)wasm_i32x4_extract_lane(dot, 3) << 48);
        acc = (acc * 1099511628211ULL) ^ mix;
        __attribute__((musttail)) return verify_tail_step(a, b, idx + 16u, len, acc);
    }
    while (idx < len) {
        if (a[idx] != b[idx]) return 0xBAD0000000000000ULL | idx;
        acc = (acc * 1099511628211ULL) ^ a[idx];
        idx++;
    }
    return acc;
}

uint64_t avif_verify_symbols_tail(const uint8_t* a, const uint8_t* b, uint32_t len) {
    return verify_tail_step(a, b, 0u, len, 0xcbf29ce484222325ULL);
}
