#include <stdint.h>
#include <wasm_simd128.h>

/* Parallel 48-entry JTLB CAM probe using Wasm 3.0 Relaxed-SIMD laneselect.
 * `tags` has 48 32-bit packed (vpn2_lo ^ (asid << 24)) keys; valid mask in `valid_flags`.
 * Returns matching index 0..47, or -1 if miss. */
int32_t r4k_jtlb_probe_simd(const int32_t *tags, const int32_t *valid_flags, int32_t needle) {
    v128_t key  = wasm_i32x4_splat(needle);
    v128_t zero = wasm_i32x4_splat(0);
    v128_t neg1 = wasm_i32x4_splat(-1);
    v128_t step = wasm_i32x4_splat(4);
    v128_t idx  = wasm_i32x4_make(0, 1, 2, 3);

    for (int i = 0; i < 48; i += 4) {
        v128_t t = wasm_v128_load(&tags[i]);
        v128_t v = wasm_v128_load(&valid_flags[i]);
        v128_t eq = wasm_v128_and(wasm_i32x4_eq(t, key), wasm_i32x4_gt(v, zero));
        v128_t hit = wasm_i32x4_relaxed_laneselect(idx, neg1, eq);
        int m = wasm_i32x4_bitmask(eq);
        if (m != 0) {
            if (m & 1) return wasm_i32x4_extract_lane(hit, 0);
            if (m & 2) return wasm_i32x4_extract_lane(hit, 1);
            if (m & 4) return wasm_i32x4_extract_lane(hit, 2);
            return wasm_i32x4_extract_lane(hit, 3);
        }
        idx = wasm_i32x4_add(idx, step);
    }
    return -1;
}

/* MDMX / R4000 vector MAC pass over 64 bytes using Relaxed-SIMD i7 dot product & exact f64 FMA */
uint64_t r4k_mdmx_mix_simd(const uint8_t *buf, uint64_t seed) {
    v128_t acc = wasm_i32x4_splat((int32_t)(seed & 0xFFFF));
    v128_t w7  = wasm_i8x16_make(3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47, 53, 59);
    for (int off = 0; off < 64; off += 16) {
        v128_t data = wasm_v128_load(&buf[off]);
        acc = wasm_i32x4_relaxed_dot_i8x16_i7x16_add(data, w7, acc);
    }
    int32_t s0 = wasm_i32x4_extract_lane(acc, 0) & 0x3FF;
    int32_t s1 = wasm_i32x4_extract_lane(acc, 1) & 0x3FF;
    int32_t s2 = wasm_i32x4_extract_lane(acc, 2) & 0x3FF;
    int32_t s3 = wasm_i32x4_extract_lane(acc, 3) & 0x3FF;

    v128_t fa = wasm_f64x2_make((double)s0, (double)s1);
    v128_t fb = wasm_f64x2_make((double)(s2 + 1), (double)(s3 + 3));
    v128_t fc = wasm_f64x2_make(7.0, 11.0);
    v128_t fm = wasm_f64x2_relaxed_madd(fa, fb, fc);
    uint64_t lo = (uint64_t)(int64_t)wasm_f64x2_extract_lane(fm, 0);
    uint64_t hi = (uint64_t)(int64_t)wasm_f64x2_extract_lane(fm, 1);
    return (hi << 32) ^ lo ^ seed;
}
