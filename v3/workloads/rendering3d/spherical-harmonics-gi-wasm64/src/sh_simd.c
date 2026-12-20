#include <stdint.h>
#include <wasm_simd128.h>

/*
 * Accumulate 12 padded SH coefficients using 3 Wasm SIMD128 f32x4 FMA steps:
 * dst[0..11] += src[0..11] * weight
 */
void sh_accumulate_probe_simd(float *dst12, const float *src12, float weight) {
    v128_t vw = wasm_f32x4_splat(weight);
    for (int i = 0; i < 12; i += 4) {
        v128_t d = wasm_v128_load(dst12 + i);
        v128_t s = wasm_v128_load(src12 + i);
        d = wasm_f32x4_add(d, wasm_f32x4_mul(s, vw));
        wasm_v128_store(dst12 + i, d);
    }
}

/*
 * Evaluate 9-coefficient Order-3 Spherical Harmonics irradiance for R, G, B
 * in parallel using SIMD128 dot products over 12-float padded probe vectors.
 */
void sh_eval_irradiance_simd(
    const float *r12,
    const float *g12,
    const float *b12,
    const float *y12,
    float *out_rgb
) {
    v128_t y0 = wasm_v128_load(y12 + 0);
    v128_t y1 = wasm_v128_load(y12 + 4);
    v128_t y2 = wasm_v128_load(y12 + 8);

    const float *ch[3] = { r12, g12, b12 };
    for (int c = 0; c < 3; c++) {
        v128_t s = wasm_f32x4_mul(wasm_v128_load(ch[c] + 0), y0);
        s = wasm_f32x4_add(s, wasm_f32x4_mul(wasm_v128_load(ch[c] + 4), y1));
        s = wasm_f32x4_add(s, wasm_f32x4_mul(wasm_v128_load(ch[c] + 8), y2));
        float lanes[4];
        wasm_v128_store(lanes, s);
        out_rgb[c] = lanes[0] + lanes[1] + lanes[2] + lanes[3];
    }
}

/*
 * SIMD128 Reinhard + gamma-2.2 tone-mapping and saturating f2i RGBA8 packing.
 */
void sh_tonemap_pack4_simd(
    const float *r4,
    const float *g4,
    const float *b4,
    uint8_t *out_rgba16
) {
    v128_t vr = wasm_v128_load(r4);
    v128_t vg = wasm_v128_load(g4);
    v128_t vb = wasm_v128_load(b4);
    v128_t one  = wasm_f32x4_splat(1.0f);
    v128_t zero = wasm_f32x4_splat(0.0f);
    v128_t c255 = wasm_f32x4_splat(255.0f);

    vr = wasm_f32x4_sqrt(wasm_f32x4_max(wasm_f32x4_div(vr, wasm_f32x4_add(vr, one)), zero));
    vg = wasm_f32x4_sqrt(wasm_f32x4_max(wasm_f32x4_div(vg, wasm_f32x4_add(vg, one)), zero));
    vb = wasm_f32x4_sqrt(wasm_f32x4_max(wasm_f32x4_div(vb, wasm_f32x4_add(vb, one)), zero));

    v128_t ir = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_min(wasm_f32x4_mul(vr, c255), c255));
    v128_t ig = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_min(wasm_f32x4_mul(vg, c255), c255));
    v128_t ib = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_min(wasm_f32x4_mul(vb, c255), c255));

    int32_t ar[4], ag[4], ab[4];
    wasm_v128_store(ar, ir);
    wasm_v128_store(ag, ig);
    wasm_v128_store(ab, ib);

    for (int i = 0; i < 4; i++) {
        out_rgba16[i * 4 + 0] = (uint8_t)ar[i];
        out_rgba16[i * 4 + 1] = (uint8_t)ag[i];
        out_rgba16[i * 4 + 2] = (uint8_t)ab[i];
        out_rgba16[i * 4 + 3] = 255u;
    }
}
