/*
 * Wasm 3.0 Relaxed-SIMD FMA & Tail-Call Kernels for DirectX BC7 (BPTC) Encoder.
 *
 * Determinism guarantee across V8 and Wasmtime:
 *   All f32x4.relaxed_madd inputs are exact integers in [-255, 255],
 *   so diff*diff <= 65025 and 16-pixel RGBA SSD <= 4,161,600 < 2^24.
 *   Every intermediate product and accumulation is exact in IEEE-754 float32
 *   regardless of FMA fusion vs mul+add rounding.
 */
#include <stdint.h>
#include <wasm_simd128.h>

/* 4x4 RGBA block exact SSD via f32x4.relaxed_madd */
uint32_t bc7_block_ssd_fma(const uint8_t* orig64, const uint8_t* dec64) {
    v128_t acc = wasm_f32x4_splat(0.0f);
    for (int i = 0; i < 64; i += 4) {
        v128_t a = wasm_f32x4_make(
            (float)orig64[i + 0], (float)orig64[i + 1],
            (float)orig64[i + 2], (float)orig64[i + 3]
        );
        v128_t b = wasm_f32x4_make(
            (float)dec64[i + 0], (float)dec64[i + 1],
            (float)dec64[i + 2], (float)dec64[i + 3]
        );
        v128_t d = wasm_f32x4_sub(a, b);
        acc = wasm_f32x4_relaxed_madd(d, d, acc);
    }
    float total =
        wasm_f32x4_extract_lane(acc, 0) +
        wasm_f32x4_extract_lane(acc, 1) +
        wasm_f32x4_extract_lane(acc, 2) +
        wasm_f32x4_extract_lane(acc, 3);
    return (uint32_t)total;
}

/* BC7 Modes 4 & 5 channel rotation across 4x4 RGBA block using i8x16.relaxed_swizzle */
void bc7_rotate_block_simd(const uint8_t* src64, uint8_t* dst64, int32_t rot) {
    /* All swizzle indices strictly in [0..15] for 100% deterministic semantics */
    v128_t perm;
    if (rot == 1) {
        /* Swap R (0) <-> A (3) across 4 RGBA pixels simultaneously */
        perm = wasm_i8x16_const(
            3, 1, 2, 0,  7, 5, 6, 4,  11, 9, 10, 8,  15, 13, 14, 12
        );
    } else if (rot == 2) {
        /* Swap G (1) <-> A (3) */
        perm = wasm_i8x16_const(
            0, 3, 2, 1,  4, 7, 6, 5,  8, 11, 10, 9,  12, 15, 14, 13
        );
    } else if (rot == 3) {
        /* Swap B (2) <-> A (3) */
        perm = wasm_i8x16_const(
            0, 1, 3, 2,  4, 5, 7, 6,  8, 9, 11, 10,  12, 13, 15, 14
        );
    } else {
        perm = wasm_i8x16_const(
            0, 1, 2, 3,  4, 5, 6, 7,  8, 9, 10, 11,  12, 13, 14, 15
        );
    }

    for (int off = 0; off < 64; off += 16) {
        v128_t v = wasm_v128_load(src64 + off);
        v128_t r = wasm_i8x16_relaxed_swizzle(v, perm);
        wasm_v128_store(dst64 + off, r);
    }
}

/*
 * Tail-call dispatched subset index quantizer (Wasm 3.0 musttail + relaxed-SIMD).
 * Quantizes pixels belonging to `subset_id` against a precomputed palette
 * `pal_rgba[num_levels * 4]` (4, 8, or 16 entries) using exact f32x4.relaxed_madd
 * and i32x4.relaxed_laneselect. Writes chosen indices into `out_idx[16]` and
 * returns total exact integer SSD error.
 */
typedef uint32_t (*QuantFn)(
    const uint8_t* block64,
    const uint8_t* part16,
    int32_t subset_id,
    const uint8_t* pal_rgba,
    int32_t has_alpha,
    int32_t idx_bits,
    uint8_t* out_idx16
);

static uint32_t quant_subset_generic(
    const uint8_t* block64,
    const uint8_t* part16,
    int32_t subset_id,
    const uint8_t* pal_rgba,
    int32_t has_alpha,
    uint8_t* out_idx16,
    int32_t num_levels
) {
    /* Load palette channels into f32x4 arrays (4 palette levels per vector) */
    v128_t pal_r[4], pal_g[4], pal_b[4], pal_a[4];
    const int groups = num_levels >> 2;
    for (int g = 0; g < groups; g++) {
        const uint8_t* p = pal_rgba + (g * 16);
        pal_r[g] = wasm_f32x4_make((float)p[0], (float)p[4], (float)p[8],  (float)p[12]);
        pal_g[g] = wasm_f32x4_make((float)p[1], (float)p[5], (float)p[9],  (float)p[13]);
        pal_b[g] = wasm_f32x4_make((float)p[2], (float)p[6], (float)p[10], (float)p[14]);
        pal_a[g] = wasm_f32x4_make((float)p[3], (float)p[7], (float)p[11], (float)p[15]);
    }

    const v128_t lane_base = wasm_i32x4_const(0, 1, 2, 3);
    const v128_t four = wasm_i32x4_splat(4);
    uint32_t total_err = 0;

    for (int i = 0; i < 16; i++) {
        if (part16[i] != (uint8_t)subset_id) continue;

        const uint8_t* px = block64 + (i * 4);
        const v128_t pr = wasm_f32x4_splat((float)px[0]);
        const v128_t pg = wasm_f32x4_splat((float)px[1]);
        const v128_t pb = wasm_f32x4_splat((float)px[2]);
        const v128_t pa = wasm_f32x4_splat((float)px[3]);

        v128_t best_err_v = wasm_i32x4_splat(0x7FFFFFFF);
        v128_t best_idx_v = wasm_i32x4_splat(0);
        v128_t cur_idx = lane_base;

        for (int g = 0; g < groups; g++) {
            v128_t dr = wasm_f32x4_sub(pr, pal_r[g]);
            v128_t dg = wasm_f32x4_sub(pg, pal_g[g]);
            v128_t db = wasm_f32x4_sub(pb, pal_b[g]);

            /* Exact integer squared Euclidean distance via relaxed FMA */
            v128_t dist = wasm_f32x4_mul(dr, dr);
            dist = wasm_f32x4_relaxed_madd(dg, dg, dist);
            dist = wasm_f32x4_relaxed_madd(db, db, dist);
            if (has_alpha) {
                v128_t da = wasm_f32x4_sub(pa, pal_a[g]);
                dist = wasm_f32x4_relaxed_madd(da, da, dist);
            }
            /* Convert exact integer floats <= 260100 to i32x4 */
            v128_t err_i = wasm_i32x4_trunc_sat_f32x4(dist);
            v128_t lt = wasm_i32x4_lt(err_i, best_err_v);
            best_err_v = wasm_i32x4_relaxed_laneselect(err_i, best_err_v, lt);
            best_idx_v = wasm_i32x4_relaxed_laneselect(cur_idx, best_idx_v, lt);
            cur_idx = wasm_i32x4_add(cur_idx, four);
        }

        /* Horizontal reduction across 4 lanes */
        int32_t e0 = wasm_i32x4_extract_lane(best_err_v, 0);
        int32_t e1 = wasm_i32x4_extract_lane(best_err_v, 1);
        int32_t e2 = wasm_i32x4_extract_lane(best_err_v, 2);
        int32_t e3 = wasm_i32x4_extract_lane(best_err_v, 3);
        int32_t i0 = wasm_i32x4_extract_lane(best_idx_v, 0);
        int32_t i1 = wasm_i32x4_extract_lane(best_idx_v, 1);
        int32_t i2 = wasm_i32x4_extract_lane(best_idx_v, 2);
        int32_t i3 = wasm_i32x4_extract_lane(best_idx_v, 3);

        int32_t best_e = e0, best_i = i0;
        if (e1 < best_e) { best_e = e1; best_i = i1; }
        if (e2 < best_e) { best_e = e2; best_i = i2; }
        if (e3 < best_e) { best_e = e3; best_i = i3; }

        out_idx16[i] = (uint8_t)best_i;
        total_err += (uint32_t)best_e;
    }

    /* For opaque RGB-only modes, add constant alpha penalty vs 255 */
    if (!has_alpha) {
        for (int i = 0; i < 16; i++) {
            if (part16[i] != (uint8_t)subset_id) continue;
            int32_t da = (int32_t)block64[i * 4 + 3] - 255;
            total_err += (uint32_t)(da * da);
        }
    }
    return total_err;
}

static uint32_t quant_4(
    const uint8_t* b, const uint8_t* p, int32_t s, const uint8_t* pal, int32_t a, int32_t ib, uint8_t* out
) {
    (void)ib;
    return quant_subset_generic(b, p, s, pal, a, out, 4);
}

static uint32_t quant_8(
    const uint8_t* b, const uint8_t* p, int32_t s, const uint8_t* pal, int32_t a, int32_t ib, uint8_t* out
) {
    (void)ib;
    return quant_subset_generic(b, p, s, pal, a, out, 8);
}

static uint32_t quant_16(
    const uint8_t* b, const uint8_t* p, int32_t s, const uint8_t* pal, int32_t a, int32_t ib, uint8_t* out
) {
    (void)ib;
    return quant_subset_generic(b, p, s, pal, a, out, 16);
}

static const QuantFn kQuantTable[3] = { quant_4, quant_8, quant_16 };

/* Tail-call indirect dispatch by index bit width (2->0, 3->1, 4->2) */
uint32_t bc7_quantize_subset_simd(
    const uint8_t* block64,
    const uint8_t* part16,
    int32_t subset_id,
    const uint8_t* pal_rgba,
    int32_t has_alpha,
    int32_t idx_bits,
    uint8_t* out_idx16
) {
    int32_t slot = idx_bits - 2;
    if (slot < 0) slot = 0;
    if (slot > 2) slot = 2;
    QuantFn fn = kQuantTable[slot];
    __attribute__((musttail)) return fn(block64, part16, subset_id, pal_rgba, has_alpha, idx_bits, out_idx16);
}

/* Scalar-channel (alpha) quantizer for BC7 Modes 4 & 5 using relaxed-SIMD FMA */
uint32_t bc7_quantize_scalar_simd(
    const uint8_t* block64,
    const uint8_t* pal_a,
    int32_t num_levels,
    uint8_t* out_idx16
) {
    v128_t pal_v[2];
    const int groups = num_levels >> 2;
    for (int g = 0; g < groups; g++) {
        const uint8_t* p = pal_a + (g * 4);
        pal_v[g] = wasm_f32x4_make((float)p[0], (float)p[1], (float)p[2], (float)p[3]);
    }
    const v128_t lane_base = wasm_i32x4_const(0, 1, 2, 3);
    const v128_t four = wasm_i32x4_splat(4);
    uint32_t total_err = 0;

    for (int i = 0; i < 16; i++) {
        v128_t pa = wasm_f32x4_splat((float)block64[i * 4 + 3]);
        v128_t best_e = wasm_i32x4_splat(0x7FFFFFFF);
        v128_t best_i = wasm_i32x4_splat(0);
        v128_t cur_i = lane_base;

        for (int g = 0; g < groups; g++) {
            v128_t da = wasm_f32x4_sub(pa, pal_v[g]);
            v128_t d2 = wasm_f32x4_relaxed_madd(da, da, wasm_f32x4_splat(0.0f));
            v128_t ei = wasm_i32x4_trunc_sat_f32x4(d2);
            v128_t lt = wasm_i32x4_lt(ei, best_e);
            best_e = wasm_i32x4_relaxed_laneselect(ei, best_e, lt);
            best_i = wasm_i32x4_relaxed_laneselect(cur_i, best_i, lt);
            cur_i = wasm_i32x4_add(cur_i, four);
        }

        int32_t e0 = wasm_i32x4_extract_lane(best_e, 0), i0 = wasm_i32x4_extract_lane(best_i, 0);
        int32_t e1 = wasm_i32x4_extract_lane(best_e, 1), i1 = wasm_i32x4_extract_lane(best_i, 1);
        int32_t e2 = wasm_i32x4_extract_lane(best_e, 2), i2 = wasm_i32x4_extract_lane(best_i, 2);
        int32_t e3 = wasm_i32x4_extract_lane(best_e, 3), i3 = wasm_i32x4_extract_lane(best_i, 3);
        int32_t be = e0, bi = i0;
        if (e1 < be) { be = e1; bi = i1; }
        if (e2 < be) { be = e2; bi = i2; }
        if (e3 < be) { be = e3; bi = i3; }
        out_idx16[i] = (uint8_t)bi;
        total_err += (uint32_t)be;
    }
    return total_err;
}
