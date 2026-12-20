#include "hdr_transfer.h"

/*
 * Fast branchless IEEE-754 SIMD128 log2(x) over x > 0:
 * Splits x = 2^e * m with m in [1, 2), transforms u = (m - 1)/(m + 1) in [0, 1/3),
 * and evaluates odd minimax polynomial log2(m) ~= (2/ln2) * u * (1 + u^2*(1/3 + u^2*(1/5 + u^2/7))).
 */
v128_t simd_log2_f32x4(v128_t x) {
    const v128_t vmin = wasm_f32x4_splat(1e-20f);
    x = wasm_f32x4_max(x, vmin);

    v128_t exp_bits = wasm_i32x4_sub(wasm_u32x4_shr(x, 23), wasm_i32x4_splat(127));
    v128_t e = wasm_f32x4_convert_i32x4(exp_bits);

    v128_t mant_bits = wasm_v128_or(
        wasm_v128_and(x, wasm_i32x4_splat(0x007FFFFF)),
        wasm_i32x4_splat(0x3F800000)
    );
    v128_t vone = wasm_f32x4_splat(1.0f);
    v128_t u = wasm_f32x4_div(wasm_f32x4_sub(mant_bits, vone), wasm_f32x4_add(mant_bits, vone));
    v128_t u2 = wasm_f32x4_mul(u, u);

    v128_t poly = wasm_f32x4_add(
        wasm_f32x4_splat(1.0f / 5.0f),
        wasm_f32x4_mul(u2, wasm_f32x4_splat(1.0f / 7.0f + 0.0022f))
    );
    poly = wasm_f32x4_add(wasm_f32x4_splat(1.0f / 3.0f), wasm_f32x4_mul(u2, poly));
    poly = wasm_f32x4_add(vone, wasm_f32x4_mul(u2, poly));

    v128_t log2_m = wasm_f32x4_mul(wasm_f32x4_mul(u, poly), wasm_f32x4_splat(2.88539008178f));
    return wasm_f32x4_add(e, log2_m);
}

/*
 * Fast branchless IEEE-754 SIMD128 exp2(x):
 * Splits x = k + f (k = floor(x), f in [0, 1)), evaluates degree-5 minimax polynomial
 * for 2^f on [0, 1), and multiplies by 2^k via integer exponent bias.
 */
v128_t simd_exp2_f32x4(v128_t x) {
    x = wasm_f32x4_min(wasm_f32x4_max(x, wasm_f32x4_splat(-126.0f)), wasm_f32x4_splat(126.0f));
    v128_t k_f = wasm_f32x4_floor(x);
    v128_t f = wasm_f32x4_sub(x, k_f);

    /* Degree-5 polynomial approximation of 2^f on [0, 1) */
    v128_t p = wasm_f32x4_splat(0.0018775767f);
    p = wasm_f32x4_add(wasm_f32x4_mul(p, f), wasm_f32x4_splat(0.0089893397f));
    p = wasm_f32x4_add(wasm_f32x4_mul(p, f), wasm_f32x4_splat(0.0558263180f));
    p = wasm_f32x4_add(wasm_f32x4_mul(p, f), wasm_f32x4_splat(0.2401536170f));
    p = wasm_f32x4_add(wasm_f32x4_mul(p, f), wasm_f32x4_splat(0.6931530730f));
    p = wasm_f32x4_add(wasm_f32x4_mul(p, f), wasm_f32x4_splat(1.0f));

    v128_t k_i = wasm_i32x4_trunc_sat_f32x4(k_f);
    v128_t scale = wasm_i32x4_shl(wasm_i32x4_add(k_i, wasm_i32x4_splat(127)), 23);
    return wasm_f32x4_mul(p, scale);
}

v128_t simd_pow_f32x4(v128_t x, v128_t p) {
    v128_t is_pos = wasm_f32x4_gt(x, wasm_f32x4_splat(1e-18f));
    v128_t res = simd_exp2_f32x4(wasm_f32x4_mul(p, simd_log2_f32x4(x)));
    return wasm_v128_and(res, is_pos);
}

v128_t pq_oetf_nits_f32x4(v128_t nits) {
    v128_t y = wasm_f32x4_mul(nits, wasm_f32x4_splat(1.0f / 10000.0f));
    y = wasm_f32x4_min(wasm_f32x4_max(y, wasm_f32x4_splat(0.0f)), wasm_f32x4_splat(1.0f));
    v128_t ym1 = simd_pow_f32x4(y, wasm_f32x4_splat(PQ_M1));
    v128_t num = wasm_f32x4_add(wasm_f32x4_splat(PQ_C1), wasm_f32x4_mul(wasm_f32x4_splat(PQ_C2), ym1));
    v128_t den = wasm_f32x4_add(wasm_f32x4_splat(1.0f), wasm_f32x4_mul(wasm_f32x4_splat(PQ_C3), ym1));
    return simd_pow_f32x4(wasm_f32x4_div(num, den), wasm_f32x4_splat(PQ_M2));
}

v128_t pq_eotf_nits_f32x4(v128_t signal) {
    v128_t n = wasm_f32x4_min(wasm_f32x4_max(signal, wasm_f32x4_splat(0.0f)), wasm_f32x4_splat(1.0f));
    v128_t np = simd_pow_f32x4(n, wasm_f32x4_splat(PQ_INV_M2));
    v128_t num = wasm_f32x4_max(wasm_f32x4_sub(np, wasm_f32x4_splat(PQ_C1)), wasm_f32x4_splat(0.0f));
    v128_t den = wasm_f32x4_max(
        wasm_f32x4_sub(wasm_f32x4_splat(PQ_C2), wasm_f32x4_mul(wasm_f32x4_splat(PQ_C3), np)),
        wasm_f32x4_splat(1e-7f)
    );
    v128_t lin = simd_pow_f32x4(wasm_f32x4_div(num, den), wasm_f32x4_splat(PQ_INV_M1));
    return wasm_f32x4_mul(lin, wasm_f32x4_splat(10000.0f));
}

v128_t hlg_oetf_f32x4(v128_t linear_scene) {
    v128_t e = wasm_f32x4_min(wasm_f32x4_max(linear_scene, wasm_f32x4_splat(0.0f)), wasm_f32x4_splat(1.0f));
    v128_t lo = wasm_f32x4_sqrt(wasm_f32x4_mul(wasm_f32x4_splat(3.0f), e));

    /* a * ln(12*e - b) + c, where ln(z) = ln(2) * log2(z) */
    v128_t arg = wasm_f32x4_max(
        wasm_f32x4_sub(wasm_f32x4_mul(wasm_f32x4_splat(12.0f), e), wasm_f32x4_splat(HLG_B)),
        wasm_f32x4_splat(1e-7f)
    );
    v128_t ln_arg = wasm_f32x4_mul(simd_log2_f32x4(arg), wasm_f32x4_splat(0.69314718056f));
    v128_t hi = wasm_f32x4_add(wasm_f32x4_mul(wasm_f32x4_splat(HLG_A), ln_arg), wasm_f32x4_splat(HLG_C));

    v128_t mask = wasm_f32x4_le(e, wasm_f32x4_splat(HLG_ONE_TWELFTH));
    return wasm_v128_bitselect(lo, hi, mask);
}

v128_t hlg_eotf_display_f32x4(v128_t signal) {
    v128_t v = wasm_f32x4_min(wasm_f32x4_max(signal, wasm_f32x4_splat(0.0f)), wasm_f32x4_splat(1.0f));
    v128_t lo = wasm_f32x4_mul(wasm_f32x4_mul(v, v), wasm_f32x4_splat(1.0f / 3.0f));

    /* (exp((v - c)/a) + b) / 12, where exp(z) = exp2(z / ln(2)) */
    v128_t exp_arg = wasm_f32x4_mul(
        wasm_f32x4_div(wasm_f32x4_sub(v, wasm_f32x4_splat(HLG_C)), wasm_f32x4_splat(HLG_A)),
        wasm_f32x4_splat(1.44269504089f)
    );
    v128_t hi = wasm_f32x4_mul(
        wasm_f32x4_add(simd_exp2_f32x4(exp_arg), wasm_f32x4_splat(HLG_B)),
        wasm_f32x4_splat(HLG_ONE_TWELFTH)
    );

    v128_t mask = wasm_f32x4_le(v, wasm_f32x4_splat(0.5f));
    v128_t scene = wasm_v128_bitselect(lo, hi, mask);

    /* Apply BT.2100 OOTF system gamma 1.2 for 1000-nit mastering display */
    return wasm_f32x4_mul(simd_pow_f32x4(scene, wasm_f32x4_splat(1.2f)), wasm_f32x4_splat(1000.0f));
}

void hdr_pq_roundtrip_quantize(
    const float *linear_nits,
    int32_t *pq12_out,
    float *reconstructed_nits,
    size_t count_vec4
) {
    const v128_t scale12 = wasm_f32x4_splat(4095.0f);
    const v128_t inv12 = wasm_f32x4_splat(1.0f / 4095.0f);
    const v128_t half = wasm_f32x4_splat(0.5f);

    for (size_t i = 0; i < count_vec4; i++) {
        v128_t nits = wasm_v128_load(&linear_nits[i * 4u]);
        v128_t pq = pq_oetf_nits_f32x4(nits);
        v128_t q12 = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_add(wasm_f32x4_mul(pq, scale12), half));
        wasm_v128_store(&pq12_out[i * 4u], q12);

        v128_t pq_deq = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(q12), inv12);
        v128_t rec = pq_eotf_nits_f32x4(pq_deq);
        wasm_v128_store(&reconstructed_nits[i * 4u], rec);
    }
}

void hdr_hlg_roundtrip_quantize(
    const float *linear_scene,
    int32_t *hlg10_out,
    float *display_nits,
    size_t count_vec4
) {
    const v128_t scale10 = wasm_f32x4_splat(1023.0f);
    const v128_t inv10 = wasm_f32x4_splat(1.0f / 1023.0f);
    const v128_t half = wasm_f32x4_splat(0.5f);

    for (size_t i = 0; i < count_vec4; i++) {
        v128_t scene = wasm_v128_load(&linear_scene[i * 4u]);
        v128_t hlg = hlg_oetf_f32x4(scene);
        v128_t q10 = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_add(wasm_f32x4_mul(hlg, scale10), half));
        wasm_v128_store(&hlg10_out[i * 4u], q10);

        v128_t hlg_deq = wasm_f32x4_mul(wasm_f32x4_convert_i32x4(q10), inv10);
        v128_t nits = hlg_eotf_display_f32x4(hlg_deq);
        wasm_v128_store(&display_nits[i * 4u], nits);
    }
}
