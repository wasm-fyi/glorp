#include "spectral.hpp"
#include <math.h>
#include <wasm_simd128.h>

namespace km {

namespace {

constexpr float K1 = 0.04f;
constexpr float K2 = 0.60f;

static inline float hsum_f32x4(v128_t v) {
    v128_t sh1 = wasm_i32x4_shuffle(v, v, 2, 3, 0, 1);
    v128_t s1 = wasm_f32x4_add(v, sh1);
    v128_t sh2 = wasm_i32x4_shuffle(s1, s1, 1, 0, 3, 2);
    v128_t s2 = wasm_f32x4_add(s1, sh2);
    return wasm_f32x4_extract_lane(s2, 0);
}

static inline float linear_to_srgb(float u) {
    if (u <= 0.0f) return 0.0f;
    if (u >= 1.0f) return 1.0f;
    if (u <= 0.0031308f) return 12.92f * u;
    return 1.055f * powf(u, 1.0f / 2.4f) - 0.055f;
}

}  // namespace

void mix_pigments_km(
    const PigmentKS pigments[NUM_PIGMENTS],
    const float weights[NUM_PIGMENTS],
    Spectrum32 &out_reflectance
) {
    const v128_t v_one = wasm_f32x4_splat(1.0f);
    const v128_t v_two = wasm_f32x4_splat(2.0f);
    const v128_t v_eps = wasm_f32x4_splat(1e-6f);
    const v128_t v_k1 = wasm_f32x4_splat(K1);
    const v128_t v_k2 = wasm_f32x4_splat(K2);
    const v128_t v_1mk1 = wasm_f32x4_splat(1.0f - K1);
    const v128_t v_1mk2 = wasm_f32x4_splat(1.0f - K2);

    for (int i = 0; i < SPEC_PADDED; i += 4) {
        v128_t k_sum = wasm_f32x4_splat(0.0f);
        v128_t s_sum = wasm_f32x4_splat(0.0f);
        for (int p = 0; p < NUM_PIGMENTS; ++p) {
            const float w = weights[p];
            if (w <= 0.0f) continue;
            const v128_t vw = wasm_f32x4_splat(w);
            k_sum = wasm_f32x4_relaxed_madd(wasm_v128_load(&pigments[p].K[i]), vw, k_sum);
            s_sum = wasm_f32x4_relaxed_madd(wasm_v128_load(&pigments[p].S[i]), vw, s_sum);
        }

        const v128_t ratio = wasm_f32x4_div(k_sum, wasm_f32x4_relaxed_max(s_sum, v_eps));
        // R_int = 1 + ratio - sqrt(ratio^2 + 2 * ratio)
        const v128_t rad = wasm_f32x4_relaxed_madd(ratio, ratio, wasm_f32x4_mul(v_two, ratio));
        const v128_t r_int = wasm_f32x4_sub(wasm_f32x4_add(v_one, ratio), wasm_f32x4_sqrt(rad));

        // Saunderson external reflectance: R = K1 + (1-K1)*(1-K2)*R_int / (1 - K2*R_int)
        const v128_t num = wasm_f32x4_mul(wasm_f32x4_mul(v_1mk1, v_1mk2), r_int);
        const v128_t den = wasm_f32x4_relaxed_nmadd(v_k2, r_int, v_one);
        const v128_t r_ext = wasm_f32x4_add(v_k1, wasm_f32x4_div(num, den));
        wasm_v128_store(&out_reflectance.v[i], r_ext);
    }
    out_reflectance.v[31] = 0.0f;
}

void glaze_km_layer(
    const PigmentKS &film_ks,
    float thickness,
    const Spectrum32 &substrate_r,
    Spectrum32 &out_r
) {
    // Non-opaque Kubelka-Munk two-layer reflectance using hyperbolic coth approximation
    for (int i = 0; i < SPEC_BANDS; ++i) {
        const float K = film_ks.K[i];
        const float S = film_ks.S[i];
        const float Rg = substrate_r.v[i];
        const float a = 1.0f + K / (S > 1e-5f ? S : 1e-5f);
        const float b = sqrtf(a * a - 1.0f);
        const float bSx = b * S * thickness;
        // coth(bSx) via exp(-2*bSx) for numerical stability
        const float e = expf(-2.0f * bSx);
        const float coth_bsx = (1.0f + e) / (1.0f - e + 1e-6f);
        const float denom = (a - Rg) + b * coth_bsx;
        const float num = 1.0f - Rg * (a - b * coth_bsx);
        float r = num / (denom > 1e-6f ? denom : 1e-6f);
        if (r < 0.0f) r = 0.0f;
        if (r > 1.0f) r = 1.0f;
        out_r.v[i] = r;
    }
    out_r.v[31] = 0.0f;
}

Rgb8 spectrum_to_srgb8(
    const Spectrum32 &refl,
    const Spectrum32 &xw,
    const Spectrum32 &yw,
    const Spectrum32 &zw
) {
    v128_t vx = wasm_f32x4_splat(0.0f);
    v128_t vy = wasm_f32x4_splat(0.0f);
    v128_t vz = wasm_f32x4_splat(0.0f);

    for (int i = 0; i < SPEC_PADDED; i += 4) {
        const v128_t vr = wasm_v128_load(&refl.v[i]);
        vx = wasm_f32x4_relaxed_madd(vr, wasm_v128_load(&xw.v[i]), vx);
        vy = wasm_f32x4_relaxed_madd(vr, wasm_v128_load(&yw.v[i]), vy);
        vz = wasm_f32x4_relaxed_madd(vr, wasm_v128_load(&zw.v[i]), vz);
    }

    const float X = hsum_f32x4(vx);
    const float Y = hsum_f32x4(vy);
    const float Z = hsum_f32x4(vz);

    // CIE XYZ (D65) -> linear sRGB
    const float lr =  3.2404542f * X - 1.5371385f * Y - 0.4985314f * Z;
    const float lg = -0.9692660f * X + 1.8760108f * Y + 0.0415560f * Z;
    const float lb =  0.0556434f * X - 0.2040259f * Y + 1.0572252f * Z;

    const v128_t srgb = wasm_f32x4_make(
        linear_to_srgb(lr),
        linear_to_srgb(lg),
        linear_to_srgb(lb),
        1.0f
    );
    const v128_t scaled = wasm_f32x4_relaxed_madd(srgb, wasm_f32x4_splat(255.0f), wasm_f32x4_splat(0.5f));
    const v128_t clamped = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(scaled, wasm_f32x4_splat(0.0f)), wasm_f32x4_splat(255.0f));
    const v128_t qi = wasm_i32x4_relaxed_trunc_f32x4(clamped);

    Rgb8 out;
    out.r = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 0));
    out.g = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 1));
    out.b = static_cast<uint8_t>(wasm_i32x4_extract_lane(qi, 2));
    out.a = 255;
    return out;
}

}  // namespace km
