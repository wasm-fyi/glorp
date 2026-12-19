#include "spectral.h"

// Schott SF11 dense flint glass Sellmeier dispersion:
// n^2(lam_um) = 1 + B1*L/(L-C1) + B2*L/(L-C2) + B3*L/(L-C3), L = lam_um^2
v128_t sellmeier_ior_sf11(v128_t lambda_nm) {
    v128_t um = wasm_f32x4_mul(lambda_nm, wasm_f32x4_splat(0.001f));
    v128_t L = wasm_f32x4_mul(um, um);

    v128_t t1 = wasm_f32x4_div(
        wasm_f32x4_mul(wasm_f32x4_splat(1.73759695f), L),
        wasm_f32x4_sub(L, wasm_f32x4_splat(0.013188707f))
    );
    v128_t t2 = wasm_f32x4_div(
        wasm_f32x4_mul(wasm_f32x4_splat(0.313747346f), L),
        wasm_f32x4_sub(L, wasm_f32x4_splat(0.0623068142f))
    );
    v128_t t3 = wasm_f32x4_div(
        wasm_f32x4_mul(wasm_f32x4_splat(1.89878101f), L),
        wasm_f32x4_sub(L, wasm_f32x4_splat(155.23629f))
    );

    v128_t n2 = wasm_f32x4_add(wasm_f32x4_splat(1.0f), wasm_f32x4_add(t1, wasm_f32x4_add(t2, t3)));
    return wasm_f32x4_sqrt(wasm_f32x4_relaxed_max(n2, wasm_f32x4_splat(1.0f)));
}

float sellmeier_ior_scalar(float lambda_nm) {
    float um = lambda_nm * 0.001f;
    float L = um * um;
    float n2 = 1.0f
        + (1.73759695f * L) / (L - 0.013188707f)
        + (0.313747346f * L) / (L - 0.0623068142f)
        + (1.89878101f * L) / (L - 155.23629f);
    return sqrtf(n2 > 1.0f ? n2 : 1.0f);
}

float fresnel_dielectric(float cos_i_in, float eta_i, float eta_t) {
    float cos_i = clampf(cos_i_in, -1.0f, 1.0f);
    if (cos_i < 0.0f) {
        float tmp = eta_i; eta_i = eta_t; eta_t = tmp;
        cos_i = -cos_i;
    }
    float sin_i = sqrtf(1.0f - cos_i * cos_i > 0.0f ? 1.0f - cos_i * cos_i : 0.0f);
    float sin_t = (eta_i / eta_t) * sin_i;
    if (sin_t >= 1.0f) return 1.0f; // Total internal reflection
    float cos_t = sqrtf(1.0f - sin_t * sin_t > 0.0f ? 1.0f - sin_t * sin_t : 0.0f);
    float rs = ((eta_t * cos_i) - (eta_i * cos_t)) / ((eta_t * cos_i) + (eta_i * cos_t));
    float rp = ((eta_i * cos_i) - (eta_t * cos_t)) / ((eta_i * cos_i) + (eta_t * cos_t));
    return 0.5f * (rs * rs + rp * rp);
}

// Airy thin-film iridescent interference reflectance across 4 wavelengths simultaneously
v128_t eval_airy_thinfilm(v128_t lambda_nm, float cos_theta, float film_nm, float n_film) {
    float sin_t2 = (1.0f - cos_theta * cos_theta) / (n_film * n_film);
    float cos_t = sqrtf(1.0f - sin_t2 > 0.0f ? 1.0f - sin_t2 : 0.0f);

    // Optical path difference = 2 * n_film * film_nm * cos_t
    float opd = 2.0f * n_film * film_nm * cos_t;
    v128_t phase = wasm_f32x4_div(wasm_f32x4_splat(6.2831853f * opd), lambda_nm);

    // Deterministic cosine interference term per lane
    float ph[4], refl[4];
    wasm_v128_store(ph, phase);
    float r01 = (1.0f - n_film) / (1.0f + n_film);
    float R01 = r01 * r01;
    float r12 = (n_film - 2.2f) / (n_film + 2.2f);
    float R12 = r12 * r12;
    float root = 2.0f * sqrtf(R01 * R12);
    for (int i = 0; i < 4; ++i) {
        float c = cosf(ph[i]);
        float num = R01 + R12 + root * c;
        float den = 1.0f + R01 * R12 + root * c;
        refl[i] = clampf(num / den + 0.35f, 0.08f, 0.96f);
    }
    return wasm_v128_load(refl);
}

// Stokes-shifted fluorescence emission: absorbs blue/UV (<485nm), re-emits green-orange (~555nm)
v128_t eval_fluorescence_rerad(v128_t lambda_nm, v128_t incoming_flux) {
    float lams[4], flux[4], out[4];
    wasm_v128_store(lams, lambda_nm);
    wasm_v128_store(flux, incoming_flux);

    float absorbed = 0.0f;
    for (int i = 0; i < 4; ++i) {
        if (lams[i] < 495.0f) {
            float abs_eff = clampf((495.0f - lams[i]) / 95.0f, 0.0f, 1.0f);
            absorbed += flux[i] * abs_eff * 0.45f;
        }
    }
    for (int i = 0; i < 4; ++i) {
        float d = (lams[i] - 555.0f) / 34.0f;
        float emit_prof = expf(-0.5f * d * d);
        out[i] = absorbed * emit_prof * 0.65f;
    }
    return wasm_v128_load(out);
}
