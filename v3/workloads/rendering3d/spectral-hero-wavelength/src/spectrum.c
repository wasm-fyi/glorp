#include "spectral.h"

// Deterministic fast expf for SIMD lanes in [-24, 12]
static inline v128_t exp_f32x4_relaxed(v128_t x) {
    v128_t xc = wasm_f32x4_relaxed_max(wasm_f32x4_splat(-24.0f),
                wasm_f32x4_relaxed_min(wasm_f32x4_splat(12.0f), x));
    const v128_t inv_ln2 = wasm_f32x4_splat(1.44269504089f);
    const v128_t ln2 = wasm_f32x4_splat(0.69314718246f);

    v128_t kf = wasm_f32x4_floor(wasm_f32x4_add(wasm_f32x4_mul(xc, inv_ln2), wasm_f32x4_splat(0.5f)));
    v128_t r = wasm_f32x4_relaxed_nmadd(kf, ln2, xc);

    v128_t p = wasm_f32x4_splat(0.041666668f);
    p = wasm_f32x4_relaxed_madd(p, r, wasm_f32x4_splat(0.166666672f));
    p = wasm_f32x4_relaxed_madd(p, r, wasm_f32x4_splat(0.500000000f));
    p = wasm_f32x4_relaxed_madd(p, r, wasm_f32x4_splat(1.000000000f));
    p = wasm_f32x4_relaxed_madd(p, r, wasm_f32x4_splat(1.000000000f));

    v128_t ki = wasm_i32x4_relaxed_trunc_f32x4(kf);
    v128_t pow2 = wasm_i32x4_shl(wasm_i32x4_add(ki, wasm_i32x4_splat(127)), 23);
    return wasm_f32x4_mul(p, pow2);
}

static inline v128_t gaussian_lobe_4(v128_t lam, float mu, float sigma_l, float sigma_r) {
    v128_t v_mu = wasm_f32x4_splat(mu);
    v128_t diff = wasm_f32x4_sub(lam, v_mu);
    v128_t lt = wasm_f32x4_lt(diff, wasm_f32x4_splat(0.0f));
    v128_t inv_s = wasm_i8x16_relaxed_laneselect(
        wasm_f32x4_splat(1.0f / sigma_l),
        wasm_f32x4_splat(1.0f / sigma_r),
        lt
    );
    v128_t t = wasm_f32x4_mul(diff, inv_s);
    v128_t neg_half_t2 = wasm_f32x4_mul(wasm_f32x4_splat(-0.5f), wasm_f32x4_mul(t, t));
    return exp_f32x4_relaxed(neg_half_t2);
}

HeroPacket hero_packet_init(float u0) {
    float l0 = LAMBDA_MIN + u0 * LAMBDA_SPAN;
    float l1 = LAMBDA_MIN + fmodf((l0 - LAMBDA_MIN) + 90.0f, LAMBDA_SPAN);
    float l2 = LAMBDA_MIN + fmodf((l0 - LAMBDA_MIN) + 180.0f, LAMBDA_SPAN);
    float l3 = LAMBDA_MIN + fmodf((l0 - LAMBDA_MIN) + 270.0f, LAMBDA_SPAN);
    HeroPacket pkt;
    pkt.lambda = wasm_f32x4_make(l0, l1, l2, l3);
    pkt.throughput = wasm_f32x4_splat(1.0f);
    pkt.radiance = wasm_f32x4_splat(0.0f);
    pkt.dispersed = 0;
    return pkt;
}

v128_t eval_d65_illuminant(v128_t lambda) {
    // Smooth Planck-like daylight spectrum peaking near 460-540nm + UV tail
    v128_t g1 = gaussian_lobe_4(lambda, 465.0f, 55.0f, 95.0f);
    v128_t g2 = gaussian_lobe_4(lambda, 560.0f, 80.0f, 110.0f);
    return wasm_f32x4_relaxed_madd(g1, wasm_f32x4_splat(12.5f), wasm_f32x4_mul(g2, wasm_f32x4_splat(10.5f)));
}

v128_t eval_material_reflectance(MaterialId mat, v128_t lambda) {
    switch (mat) {
        case MAT_DIFFUSE_WHITE:
            return wasm_f32x4_splat(0.76f);
        case MAT_DIFFUSE_RED: {
            v128_t r_lobe = gaussian_lobe_4(lambda, 645.0f, 45.0f, 75.0f);
            return wasm_f32x4_relaxed_madd(r_lobe, wasm_f32x4_splat(0.72f), wasm_f32x4_splat(0.08f));
        }
        case MAT_DIFFUSE_BLUE: {
            v128_t b_lobe = gaussian_lobe_4(lambda, 455.0f, 45.0f, 55.0f);
            return wasm_f32x4_relaxed_madd(b_lobe, wasm_f32x4_splat(0.74f), wasm_f32x4_splat(0.08f));
        }
        case MAT_DIFFUSE_GOLD: {
            v128_t y_lobe = gaussian_lobe_4(lambda, 600.0f, 55.0f, 120.0f);
            return wasm_f32x4_relaxed_madd(y_lobe, wasm_f32x4_splat(0.78f), wasm_f32x4_splat(0.10f));
        }
        case MAT_FLUORESCENT: {
            // Reflects green-yellow & strongly absorbs UV/blue for Stokes shift
            v128_t g_lobe = gaussian_lobe_4(lambda, 545.0f, 32.0f, 45.0f);
            return wasm_f32x4_relaxed_madd(g_lobe, wasm_f32x4_splat(0.60f), wasm_f32x4_splat(0.12f));
        }
        default:
            return wasm_f32x4_splat(0.85f);
    }
}

// Wyman, Sloan, Shirley (2013) analytic CIE 1931 2-deg XYZ color matching curves in 4-wide SIMD
void packet_to_xyz(v128_t lambda, v128_t rad, float* out_x, float* out_y, float* out_z) {
    v128_t xbar = wasm_f32x4_relaxed_madd(
        gaussian_lobe_4(lambda, 595.8f, 33.3f, 26.6f), wasm_f32x4_splat(1.056f),
        wasm_f32x4_relaxed_madd(
            gaussian_lobe_4(lambda, 446.8f, 19.4f, 20.7f), wasm_f32x4_splat(0.362f),
            wasm_f32x4_mul(gaussian_lobe_4(lambda, 501.1f, 20.4f, 26.2f), wasm_f32x4_splat(-0.065f))
        )
    );
    v128_t ybar = wasm_f32x4_relaxed_madd(
        gaussian_lobe_4(lambda, 568.8f, 46.9f, 40.5f), wasm_f32x4_splat(0.821f),
        wasm_f32x4_mul(gaussian_lobe_4(lambda, 530.9f, 16.3f, 31.1f), wasm_f32x4_splat(0.286f))
    );
    v128_t zbar = wasm_f32x4_relaxed_madd(
        gaussian_lobe_4(lambda, 437.0f, 11.8f, 36.0f), wasm_f32x4_splat(1.217f),
        wasm_f32x4_mul(gaussian_lobe_4(lambda, 459.0f, 26.0f, 13.8f), wasm_f32x4_splat(0.681f))
    );

    // Monte Carlo spectral integral scale: LAMBDA_SPAN / (4 bands * 106.856 CIE Y-integral)
    const v128_t scale = wasm_f32x4_splat(LAMBDA_SPAN / (4.0f * 106.856f));
    v128_t rx = wasm_f32x4_mul(wasm_f32x4_mul(rad, xbar), scale);
    v128_t ry = wasm_f32x4_mul(wasm_f32x4_mul(rad, ybar), scale);
    v128_t rz = wasm_f32x4_mul(wasm_f32x4_mul(rad, zbar), scale);

    float ax[4], ay[4], az[4];
    wasm_v128_store(ax, rx);
    wasm_v128_store(ay, ry);
    wasm_v128_store(az, rz);

    *out_x = ax[0] + ax[1] + ax[2] + ax[3];
    *out_y = ay[0] + ay[1] + ay[2] + ay[3];
    *out_z = az[0] + az[1] + az[2] + az[3];
}

Vec3 xyz_to_linear_srgb(float X, float Y, float Z) {
    float r =  3.2404542f * X - 1.5371385f * Y - 0.4985314f * Z;
    float g = -0.9692660f * X + 1.8760108f * Y + 0.0415560f * Z;
    float b =  0.0556434f * X - 0.2040259f * Y + 1.0572252f * Z;
    return v3(r > 0.0f ? r : 0.0f, g > 0.0f ? g : 0.0f, b > 0.0f ? b : 0.0f);
}
