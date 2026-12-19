#include "span.h"
#include <math.h>

/* CME SPAN 16-scenario standard price & volatility scan multipliers:
 *  0,1:   0, +vol / -vol
 *  2,3: +1/3, +vol / -vol
 *  4,5: -1/3, +vol / -vol
 *  6,7: +2/3, +vol / -vol
 *  8,9: -2/3, +vol / -vol
 * 10,11: +3/3, +vol / -vol
 * 12,13: -3/3, +vol / -vol
 * 14,15: +2.0x, -2.0x (extreme price move, 0 vol shift, 35% loss weight)
 */
static const float _Alignas(16) G_PX_MULT[16] = {
     0.0f,         0.0f,
     1.0f / 3.0f,  1.0f / 3.0f,
    -1.0f / 3.0f, -1.0f / 3.0f,
     2.0f / 3.0f,  2.0f / 3.0f,
    -2.0f / 3.0f, -2.0f / 3.0f,
     1.0f,         1.0f,
    -1.0f,        -1.0f,
     2.0f,        -2.0f
};

static const float _Alignas(16) G_VOL_MULT[16] = {
    1.0f, -1.0f,
    1.0f, -1.0f,
    1.0f, -1.0f,
    1.0f, -1.0f,
    1.0f, -1.0f,
    1.0f, -1.0f,
    1.0f, -1.0f,
    0.0f,  0.0f
};

static const float _Alignas(16) G_SCEN_WEIGHT[16] = {
    1.0f, 1.0f, 1.0f, 1.0f,
    1.0f, 1.0f, 1.0f, 1.0f,
    1.0f, 1.0f, 1.0f, 1.0f,
    1.0f, 1.0f, 0.35f, 0.35f
};

/* Vectorized fast normal CDF N(x) using Abramowitz & Stegun 7.1.26 rational polynomial
 * evaluated via Wasm 3.0 relaxed-SIMD FMA (wasm_f32x4_relaxed_madd). */
static inline v128_t norm_cdf_f32x4(v128_t x) {
    const v128_t zero = wasm_f32x4_splat(0.0f);
    const v128_t one  = wasm_f32x4_splat(1.0f);
    const v128_t half = wasm_f32x4_splat(0.5f);
    const v128_t inv_sqrt2 = wasm_f32x4_splat(0.70710678f);

    v128_t abs_x = wasm_f32x4_abs(x);
    v128_t z = wasm_f32x4_mul(abs_x, inv_sqrt2);

    const v128_t p  = wasm_f32x4_splat(0.3275911f);
    const v128_t a1 = wasm_f32x4_splat(0.254829592f);
    const v128_t a2 = wasm_f32x4_splat(-0.284496736f);
    const v128_t a3 = wasm_f32x4_splat(1.421413741f);
    const v128_t a4 = wasm_f32x4_splat(-1.453152027f);
    const v128_t a5 = wasm_f32x4_splat(1.061405429f);

    v128_t t = wasm_f32x4_div(one, wasm_f32x4_relaxed_madd(p, z, one));

    /* Horner evaluation with relaxed_madd: poly = ((((a5*t + a4)*t + a3)*t + a2)*t + a1)*t */
    v128_t poly = wasm_f32x4_relaxed_madd(a5, t, a4);
    poly = wasm_f32x4_relaxed_madd(poly, t, a3);
    poly = wasm_f32x4_relaxed_madd(poly, t, a2);
    poly = wasm_f32x4_relaxed_madd(poly, t, a1);
    poly = wasm_f32x4_mul(poly, t);

    /* exp(-z^2) evaluated lane-wise for exact agreement with scalar expf */
    float z2_arr[4];
    v128_t z2 = wasm_f32x4_mul(z, z);
    wasm_v128_store(z2_arr, z2);
    float _Alignas(16) ez_arr[4] = {
        expf(-z2_arr[0]),
        expf(-z2_arr[1]),
        expf(-z2_arr[2]),
        expf(-z2_arr[3])
    };
    v128_t ez = wasm_v128_load(ez_arr);

    /* erf(|x|/sqrt(2)) = 1 - poly * ez */
    v128_t erfc_z = wasm_f32x4_mul(poly, ez);
    v128_t cdf_pos = wasm_f32x4_relaxed_nmadd(half, erfc_z, one);
    v128_t cdf_neg = wasm_f32x4_mul(half, erfc_z);

    /* Select cdf_pos if x >= 0 else cdf_neg via relaxed_laneselect */
    v128_t neg_mask = wasm_f32x4_lt(x, zero);
    return wasm_i32x4_relaxed_laneselect(cdf_neg, cdf_pos, neg_mask);
}

static float scalar_norm_cdf(float x) {
    v128_t v = norm_cdf_f32x4(wasm_f32x4_splat(x));
    return wasm_f32x4_extract_lane(v, 0);
}

static void black76_4x(
    v128_t fwd,
    v128_t vol,
    float strike,
    float ttm,
    float df,
    int is_call,
    v128_t *out_px
) {
    const v128_t min_v = wasm_f32x4_splat(0.02f);
    const v128_t min_f = wasm_f32x4_splat(1.0e-4f);
    fwd = wasm_f32x4_relaxed_max(fwd, min_f);
    vol = wasm_f32x4_relaxed_max(vol, min_v);

    float sqrt_t = sqrtf(ttm);
    v128_t vsqrt_t = wasm_f32x4_splat(sqrt_t);
    v128_t vol_sqt = wasm_f32x4_mul(vol, vsqrt_t);

    float fwd_arr[4];
    wasm_v128_store(fwd_arr, fwd);
    float _Alignas(16) ln_fk_arr[4] = {
        logf(fwd_arr[0] / strike),
        logf(fwd_arr[1] / strike),
        logf(fwd_arr[2] / strike),
        logf(fwd_arr[3] / strike)
    };
    v128_t ln_fk = wasm_v128_load(ln_fk_arr);

    v128_t half_var = wasm_f32x4_mul(wasm_f32x4_splat(0.5f * ttm), wasm_f32x4_mul(vol, vol));
    v128_t d1 = wasm_f32x4_div(wasm_f32x4_add(ln_fk, half_var), vol_sqt);
    v128_t d2 = wasm_f32x4_sub(d1, vol_sqt);

    v128_t nd1 = norm_cdf_f32x4(d1);
    v128_t nd2 = norm_cdf_f32x4(d2);
    v128_t v_k = wasm_f32x4_splat(strike);
    v128_t v_df = wasm_f32x4_splat(df);

    if (is_call) {
        v128_t diff = wasm_f32x4_relaxed_nmadd(v_k, nd2, wasm_f32x4_mul(fwd, nd1));
        *out_px = wasm_f32x4_mul(v_df, diff);
    } else {
        v128_t one = wasm_f32x4_splat(1.0f);
        v128_t nmd1 = wasm_f32x4_sub(one, nd1);
        v128_t nmd2 = wasm_f32x4_sub(one, nd2);
        v128_t diff = wasm_f32x4_relaxed_nmadd(fwd, nmd1, wasm_f32x4_mul(v_k, nmd2));
        *out_px = wasm_f32x4_mul(v_df, diff);
    }
}

void span_price_position_16(
    const SpanPosition *pos,
    const CommoditySpec *comm,
    PositionRiskArray *out_arr
) {
    float mult_qty = pos->qty * comm->contract_mult;

    if (pos->kind == INSTR_FUTURE) {
        out_arr->base_value = 0.0f;
        out_arr->delta = pos->qty;
        v128_t v_psr = wasm_f32x4_splat(comm->price_scan_range);
        v128_t v_mq  = wasm_f32x4_splat(mult_qty);
        for (int g = 0; g < 16; g += 4) {
            v128_t m = wasm_v128_load(&G_PX_MULT[g]);
            v128_t w = wasm_v128_load(&G_SCEN_WEIGHT[g]);
            v128_t pnl = wasm_f32x4_mul(wasm_f32x4_mul(m, v_psr), wasm_f32x4_mul(v_mq, w));
            wasm_v128_store(&out_arr->scen_pnl[g], pnl);
        }
        return;
    }

    int is_call = (pos->kind == INSTR_CALL);
    float base_vol = comm->base_vol + pos->vol_skew;
    if (base_vol < 0.03f) base_vol = 0.03f;
    float ttm = pos->ttm_years > 0.01f ? pos->ttm_years : 0.01f;
    float df = expf(-comm->risk_free_rate * ttm);

    /* Base Black-76 price and delta */
    float sqrt_t = sqrtf(ttm);
    float vsqt = base_vol * sqrt_t;
    float d1 = (logf(comm->underlying_px / pos->strike) + 0.5f * base_vol * base_vol * ttm) / vsqt;
    float d2 = d1 - vsqt;
    float nd1 = scalar_norm_cdf(d1);
    float nd2 = scalar_norm_cdf(d2);
    float base_px = is_call
        ? df * (comm->underlying_px * nd1 - pos->strike * nd2)
        : df * (pos->strike * (1.0f - nd2) - comm->underlying_px * (1.0f - nd1));

    float opt_delta = is_call ? df * nd1 : df * (nd1 - 1.0f);
    out_arr->base_value = base_px * mult_qty;
    out_arr->delta = pos->qty * opt_delta;

    v128_t v_f0   = wasm_f32x4_splat(comm->underlying_px);
    v128_t v_psr  = wasm_f32x4_splat(comm->price_scan_range);
    v128_t v_vol0 = wasm_f32x4_splat(base_vol);
    v128_t v_vsh  = wasm_f32x4_splat(comm->vol_scan_shift);
    v128_t v_base = wasm_f32x4_splat(base_px);
    v128_t v_mq   = wasm_f32x4_splat(mult_qty);

    for (int g = 0; g < 16; g += 4) {
        v128_t pm = wasm_v128_load(&G_PX_MULT[g]);
        v128_t vm = wasm_v128_load(&G_VOL_MULT[g]);
        v128_t sw = wasm_v128_load(&G_SCEN_WEIGHT[g]);

        v128_t f_sc = wasm_f32x4_relaxed_madd(pm, v_psr, v_f0);
        v128_t v_sc = wasm_f32x4_relaxed_madd(vm, v_vsh, v_vol0);
        v128_t px_sc;
        black76_4x(f_sc, v_sc, pos->strike, ttm, df, is_call, &px_sc);

        v128_t dp = wasm_f32x4_sub(px_sc, v_base);
        v128_t pnl = wasm_f32x4_mul(wasm_f32x4_mul(dp, v_mq), sw);
        wasm_v128_store(&out_arr->scen_pnl[g], pnl);
    }
}
