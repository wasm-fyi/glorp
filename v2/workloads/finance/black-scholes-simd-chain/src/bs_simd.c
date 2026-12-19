#include "bs_simd.h"
#include "glorp_shim.h"
#include <wasm_simd128.h>

static inline v128_t simd_exp_f32x4(v128_t x) {
    /* Clamp to safe IEEE-754 float range */
    const v128_t hi = wasm_f32x4_splat(88.0f);
    const v128_t lo = wasm_f32x4_splat(-88.0f);
    x = wasm_f32x4_min(wasm_f32x4_max(x, lo), hi);

    const v128_t inv_ln2 = wasm_f32x4_splat(1.4426950408889634f);
    const v128_t ln2_hi  = wasm_f32x4_splat(0.693145751953125f);
    const v128_t ln2_lo  = wasm_f32x4_splat(1.4286068203094172e-6f);

    v128_t n_f = wasm_f32x4_nearest(wasm_f32x4_mul(x, inv_ln2));
    v128_t r = wasm_f32x4_sub(x, wasm_f32x4_mul(n_f, ln2_hi));
    r = wasm_f32x4_sub(r, wasm_f32x4_mul(n_f, ln2_lo));

    /* Degree-5 Taylor polynomial for exp(r) on |r| <= ln(2)/2 */
    v128_t p = wasm_f32x4_splat(0.0083333338f);
    p = wasm_f32x4_add(wasm_f32x4_mul(p, r), wasm_f32x4_splat(0.041666667f));
    p = wasm_f32x4_add(wasm_f32x4_mul(p, r), wasm_f32x4_splat(0.16666667f));
    p = wasm_f32x4_add(wasm_f32x4_mul(p, r), wasm_f32x4_splat(0.5f));
    p = wasm_f32x4_add(wasm_f32x4_mul(p, r), wasm_f32x4_splat(1.0f));
    p = wasm_f32x4_add(wasm_f32x4_mul(p, r), wasm_f32x4_splat(1.0f));

    v128_t n_i = wasm_i32x4_trunc_sat_f32x4(n_f);
    v128_t pow2 = wasm_i32x4_shl(wasm_i32x4_add(n_i, wasm_i32x4_splat(127)), 23);
    return wasm_f32x4_mul(p, pow2);
}

static inline v128_t simd_log_f32x4(v128_t x) {
    /* Range reduction x = 2^e * m, m in [sqrt(0.5), sqrt(2)) */
    const v128_t min_pos = wasm_f32x4_splat(1.0e-30f);
    x = wasm_f32x4_max(x, min_pos);

    const v128_t mant_mask = wasm_i32x4_splat(0x007FFFFF);
    const v128_t half_exp  = wasm_i32x4_splat(0x3F000000);
    const v128_t sqrt_half = wasm_f32x4_splat(0.7071067811865475f);
    const v128_t one       = wasm_f32x4_splat(1.0f);
    const v128_t two       = wasm_f32x4_splat(2.0f);

    v128_t e_raw = wasm_i32x4_sub(wasm_u32x4_shr(x, 23), wasm_i32x4_splat(126));
    v128_t e_f   = wasm_f32x4_convert_i32x4(e_raw);
    v128_t m     = wasm_v128_or(wasm_v128_and(x, mant_mask), half_exp);

    /* If m < sqrt(0.5), m *= 2 and e -= 1 */
    v128_t lt_mask = wasm_f32x4_lt(m, sqrt_half);
    m = wasm_v128_bitselect(wasm_f32x4_mul(m, two), m, lt_mask);
    e_f = wasm_v128_bitselect(wasm_f32x4_sub(e_f, one), e_f, lt_mask);

    /* u = (m - 1) / (m + 1), ln(m) = 2 * u * (1 + u^2/3 + u^4/5 + u^6/7 + u^8/9) */
    v128_t u = wasm_f32x4_div(wasm_f32x4_sub(m, one), wasm_f32x4_add(m, one));
    v128_t u2 = wasm_f32x4_mul(u, u);

    v128_t poly = wasm_f32x4_splat(1.0f / 9.0f);
    poly = wasm_f32x4_add(wasm_f32x4_mul(poly, u2), wasm_f32x4_splat(1.0f / 7.0f));
    poly = wasm_f32x4_add(wasm_f32x4_mul(poly, u2), wasm_f32x4_splat(1.0f / 5.0f));
    poly = wasm_f32x4_add(wasm_f32x4_mul(poly, u2), wasm_f32x4_splat(1.0f / 3.0f));
    poly = wasm_f32x4_add(wasm_f32x4_mul(poly, u2), one);

    v128_t ln_m = wasm_f32x4_mul(wasm_f32x4_mul(two, u), poly);
    return wasm_f32x4_add(ln_m, wasm_f32x4_mul(e_f, wasm_f32x4_splat(0.6931471805599453f)));
}

static inline void simd_norm_cdf_pdf_f32x4(v128_t x, v128_t *out_cdf, v128_t *out_pdf) {
    const v128_t inv_sqrt_2pi = wasm_f32x4_splat(0.3989422804014327f);
    const v128_t neg_half     = wasm_f32x4_splat(-0.5f);
    const v128_t one          = wasm_f32x4_splat(1.0f);
    const v128_t zero         = wasm_f32x4_splat(0.0f);
    const v128_t p_const      = wasm_f32x4_splat(0.2316419f);

    v128_t pdf = wasm_f32x4_mul(inv_sqrt_2pi, simd_exp_f32x4(wasm_f32x4_mul(neg_half, wasm_f32x4_mul(x, x))));
    v128_t ax  = wasm_f32x4_abs(x);
    v128_t t   = wasm_f32x4_div(one, wasm_f32x4_add(one, wasm_f32x4_mul(p_const, ax)));

    /* Abramowitz & Stegun 26.2.17 polynomial */
    v128_t poly = wasm_f32x4_splat(1.330274429f);
    poly = wasm_f32x4_add(wasm_f32x4_mul(poly, t), wasm_f32x4_splat(-1.821255978f));
    poly = wasm_f32x4_add(wasm_f32x4_mul(poly, t), wasm_f32x4_splat(1.781477937f));
    poly = wasm_f32x4_add(wasm_f32x4_mul(poly, t), wasm_f32x4_splat(-0.356563782f));
    poly = wasm_f32x4_add(wasm_f32x4_mul(poly, t), wasm_f32x4_splat(0.319381530f));
    poly = wasm_f32x4_mul(poly, t);

    v128_t pos_cdf = wasm_f32x4_sub(one, wasm_f32x4_mul(pdf, poly));
    v128_t neg_cdf = wasm_f32x4_sub(one, pos_cdf);
    v128_t neg_mask = wasm_f32x4_lt(x, zero);

    *out_cdf = wasm_v128_bitselect(neg_cdf, pos_cdf, neg_mask);
    *out_pdf = pdf;
}

OptionChainSOA bs_chain_alloc(size_t count) {
    OptionChainSOA c;
    c.count      = count;
    c.spot       = (float *)glorp_malloc(count * sizeof(float));
    c.strike     = (float *)glorp_malloc(count * sizeof(float));
    c.expiry     = (float *)glorp_malloc(count * sizeof(float));
    c.rate       = (float *)glorp_malloc(count * sizeof(float));
    c.vol        = (float *)glorp_malloc(count * sizeof(float));
    c.call_px    = (float *)glorp_malloc(count * sizeof(float));
    c.put_px     = (float *)glorp_malloc(count * sizeof(float));
    c.call_delta = (float *)glorp_malloc(count * sizeof(float));
    c.vega       = (float *)glorp_malloc(count * sizeof(float));
    return c;
}

void bs_chain_populate(OptionChainSOA *chain, uint64_t seed, float spot_center, float vol_shift, float rate_base) {
    uint64_t rng = seed;
    static const float tenors[8] = { 0.0833333f, 0.1666667f, 0.25f, 0.5f, 0.75f, 1.0f, 1.5f, 2.0f };

    for (size_t i = 0; i < chain->count; i++) {
        uint64_t u0 = glorp_splitmix64(&rng);
        uint64_t u1 = glorp_splitmix64(&rng);
        float moneyness = 0.65f + 0.70f * ((float)(u0 & 0xFFFFu) / 65535.0f);
        float t = tenors[(i >> 4) & 7u];
        float spot_jit = spot_center * (0.97f + 0.06f * ((float)((u0 >> 16) & 0xFFFFu) / 65535.0f));
        float skew = 0.18f * (1.0f - moneyness) * (1.0f - moneyness);
        float term_vol = vol_shift + 0.16f + skew + 0.04f * ((float)(u1 & 0xFFFFu) / 65535.0f);

        chain->spot[i]   = spot_jit;
        chain->strike[i] = spot_center * moneyness;
        chain->expiry[i] = t;
        chain->rate[i]   = rate_base + 0.005f * (t - 0.5f);
        chain->vol[i]    = term_vol;
    }
}

void bs_chain_price_simd(OptionChainSOA *chain) {
    const v128_t half = wasm_f32x4_splat(0.5f);

    for (size_t i = 0; i < chain->count; i += 4) {
        v128_t S     = wasm_v128_load(&chain->spot[i]);
        v128_t K     = wasm_v128_load(&chain->strike[i]);
        v128_t T     = wasm_v128_load(&chain->expiry[i]);
        v128_t r     = wasm_v128_load(&chain->rate[i]);
        v128_t sigma = wasm_v128_load(&chain->vol[i]);

        v128_t sqrtT   = wasm_f32x4_sqrt(T);
        v128_t volSqrt = wasm_f32x4_mul(sigma, sqrtT);
        v128_t logSK   = simd_log_f32x4(wasm_f32x4_div(S, K));
        v128_t halfV2  = wasm_f32x4_mul(half, wasm_f32x4_mul(sigma, sigma));
        v128_t drift   = wasm_f32x4_mul(wasm_f32x4_add(r, halfV2), T);

        v128_t d1 = wasm_f32x4_div(wasm_f32x4_add(logSK, drift), volSqrt);
        v128_t d2 = wasm_f32x4_sub(d1, volSqrt);

        v128_t Nd1, pdf_d1, Nd2, unused_pdf;
        simd_norm_cdf_pdf_f32x4(d1, &Nd1, &pdf_d1);
        simd_norm_cdf_pdf_f32x4(d2, &Nd2, &unused_pdf);

        v128_t disc   = simd_exp_f32x4(wasm_f32x4_neg(wasm_f32x4_mul(r, T)));
        v128_t K_disc = wasm_f32x4_mul(K, disc);

        v128_t call_px = wasm_f32x4_sub(wasm_f32x4_mul(S, Nd1), wasm_f32x4_mul(K_disc, Nd2));
        /* Put via put-call parity: P = C - S + K*exp(-rT) */
        v128_t put_px  = wasm_f32x4_add(wasm_f32x4_sub(call_px, S), K_disc);
        v128_t vega    = wasm_f32x4_mul(wasm_f32x4_mul(S, sqrtT), pdf_d1);

        wasm_v128_store(&chain->call_px[i], call_px);
        wasm_v128_store(&chain->put_px[i], put_px);
        wasm_v128_store(&chain->call_delta[i], Nd1);
        wasm_v128_store(&chain->vega[i], vega);
    }
}

uint64_t bs_chain_verify_and_hash(const OptionChainSOA *chain, uint64_t h) {
    const v128_t scale_px = wasm_f32x4_splat(1000.0f);
    const v128_t scale_gr = wasm_f32x4_splat(10000.0f);
    int32_t lane_buf[4];

    for (size_t i = 0; i < chain->count; i += 4) {
        v128_t c_v = wasm_v128_load(&chain->call_px[i]);
        v128_t p_v = wasm_v128_load(&chain->put_px[i]);
        v128_t d_v = wasm_v128_load(&chain->call_delta[i]);
        v128_t v_v = wasm_v128_load(&chain->vega[i]);

        v128_t qc = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(c_v, scale_px));
        v128_t qp = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(p_v, scale_px));
        v128_t qd = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(d_v, scale_gr));
        v128_t qv = wasm_i32x4_trunc_sat_f32x4(wasm_f32x4_mul(v_v, scale_px));

        v128_t mix = wasm_i32x4_add(
            wasm_v128_xor(qc, wasm_i32x4_shl(qp, 7)),
            wasm_v128_xor(qd, wasm_i32x4_shl(qv, 11))
        );
        wasm_v128_store(lane_buf, mix);
        for (int k = 0; k < 4; k++) {
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)lane_buf[k]);
        }
    }
    return h;
}
