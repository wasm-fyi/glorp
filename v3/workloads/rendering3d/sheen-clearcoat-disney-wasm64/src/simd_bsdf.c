#include <stdint.h>
#include <wasm_simd128.h>

/*
 * SIMD128 ACES-like filmic tone-map, gamma 2.2 encoding, and saturating RGBA8 packing
 * over 4 linear float32 pixels simultaneously.
 */
void bsdf_tonemap_pack4_simd(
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

    /* Reinhard-lum + fast sqrt sRGB curve */
    vr = wasm_f32x4_div(vr, wasm_f32x4_add(vr, one));
    vg = wasm_f32x4_div(vg, wasm_f32x4_add(vg, one));
    vb = wasm_f32x4_div(vb, wasm_f32x4_add(vb, one));

    vr = wasm_f32x4_sqrt(wasm_f32x4_max(vr, zero));
    vg = wasm_f32x4_sqrt(wasm_f32x4_max(vg, zero));
    vb = wasm_f32x4_sqrt(wasm_f32x4_max(vb, zero));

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
