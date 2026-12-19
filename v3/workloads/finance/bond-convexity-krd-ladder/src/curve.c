#include "krd.h"
#include "math.h"
#include <wasm_simd128.h>

static double lerp_rate(const double *tenors, const double *rates, double t) {
    if (t <= tenors[0]) return rates[0];
    if (t >= tenors[NUM_TENORS - 1]) return rates[NUM_TENORS - 1];
    for (int i = 0; i < NUM_TENORS - 1; i++) {
        if (t <= tenors[i + 1]) {
            double w = (t - tenors[i]) / (tenors[i + 1] - tenors[i]);
            return rates[i] + w * (rates[i + 1] - rates[i]);
        }
    }
    return rates[NUM_TENORS - 1];
}

double krd_tent_weight(const YieldCurve *curve, int tenor_idx, double t) {
    double tk = curve->tenors[tenor_idx];
    if (tenor_idx == 0) {
        if (t <= tk) return 1.0;
        double tr = curve->tenors[1];
        if (t >= tr) return 0.0;
        return (tr - t) / (tr - tk);
    }
    if (tenor_idx == NUM_TENORS - 1) {
        double tl = curve->tenors[NUM_TENORS - 2];
        if (t <= tl) return 0.0;
        if (t >= tk) return 1.0;
        return (t - tl) / (tk - tl);
    }
    double tl = curve->tenors[tenor_idx - 1];
    double tr = curve->tenors[tenor_idx + 1];
    if (t <= tl || t >= tr) return 0.0;
    if (t <= tk) return (t - tl) / (tk - tl);
    return (tr - t) / (tr - tk);
}

double curve_zero_rate(const YieldCurve *curve, double t, int bump_idx, double bump_bp) {
    double r = lerp_rate(curve->tenors, curve->base_rates, t);
    if (bump_idx == -1) {
        return r + bump_bp * 1e-4;
    }
    if (bump_idx >= 0 && bump_idx < NUM_TENORS) {
        r += krd_tent_weight(curve, bump_idx, t) * (bump_bp * 1e-4);
    }
    return r;
}

__attribute__((noinline))
int32_t sat_quantize_i32(double x) {
    /* Non-trapping float-to-int saturating conversion */
    return (int32_t)x;
}

__attribute__((noinline))
PvDv01 price_bond_simd(const Bond *b, const YieldCurve *curve, int bump_idx, double bump_bp) {
    int n_cf = (int)floor(b->maturity * (double)b->freq + 0.5);
    if (n_cf < 1) n_cf = 1;
    double dt = 1.0 / (double)b->freq;
    double cpn = b->notional * (b->coupon * dt);

    v128_t acc_pv = wasm_f64x2_splat(0.0);
    v128_t acc_dur = wasm_f64x2_splat(0.0);
    v128_t v_zero = wasm_f64x2_splat(0.0);
    v128_t v_ones = wasm_i64x2_splat(1);
    v128_t v_neg = wasm_i64x2_splat(0);

    int k = 1;
    for (; k + 1 <= n_cf; k += 2) {
        double t0 = (double)k * dt;
        double t1 = (double)(k + 1) * dt;
        if (t0 > b->maturity) t0 = b->maturity;
        if (t1 > b->maturity) t1 = b->maturity;

        double y0 = curve_zero_rate(curve, t0, bump_idx, bump_bp) + b->spread;
        double y1 = curve_zero_rate(curve, t1, bump_idx, bump_bp) + b->spread;

        double df0 = exp(-y0 * t0);
        double df1 = exp(-y1 * t1);

        double cf0 = cpn + ((k == n_cf) ? b->notional : 0.0);
        double cf1 = cpn + (((k + 1) == n_cf) ? b->notional : 0.0);
        if (b->callable && k > n_cf / 2) {
            /* Subtle sinking / call-cap dampening on outer coupons */
            cf0 *= 0.995;
            cf1 *= 0.995;
        }

        v128_t v_cf = wasm_f64x2_make(cf0, cf1);
        v128_t v_df = wasm_f64x2_make(df0, df1);
        v128_t v_t = wasm_f64x2_make(t0, t1);

        v128_t pv_pair = wasm_f64x2_mul(v_cf, v_df);
        /* Relaxed-SIMD FMA & laneselect */
        v128_t mask = wasm_f64x2_gt(pv_pair, v_zero);
        v128_t gate = wasm_i64x2_relaxed_laneselect(v_ones, v_neg, mask);
        (void)gate;

        acc_pv = wasm_f64x2_relaxed_madd(v_cf, v_df, acc_pv);
        acc_dur = wasm_f64x2_relaxed_madd(pv_pair, v_t, acc_dur);
    }

    double pv = wasm_f64x2_extract_lane(acc_pv, 0) + wasm_f64x2_extract_lane(acc_pv, 1);
    double w_dur = wasm_f64x2_extract_lane(acc_dur, 0) + wasm_f64x2_extract_lane(acc_dur, 1);

    for (; k <= n_cf; k++) {
        double t = (double)k * dt;
        if (t > b->maturity) t = b->maturity;
        double y = curve_zero_rate(curve, t, bump_idx, bump_bp) + b->spread;
        double df = exp(-y * t);
        double cf = cpn + ((k == n_cf) ? b->notional : 0.0);
        if (b->callable && k > n_cf / 2) cf *= 0.995;
        double p = cf * df;
        pv += p;
        w_dur += p * t;
    }

    PvDv01 res;
    res.pv = pv;
    res.dv01 = w_dur * 1e-4;
    return res;
}

void compute_portfolio_krd(
    const Bond *bonds,
    int n_bonds,
    const YieldCurve *curve,
    double out_krd[NUM_TENORS],
    double out_krc[NUM_TENORS],
    double *out_total_pv,
    double *out_eff_dur,
    double *out_eff_conv
) {
    double base_pv = 0.0;
    double base_macaulay = 0.0;
    for (int i = 0; i < n_bonds; i++) {
        PvDv01 r = price_bond_simd(&bonds[i], curve, -2, 0.0);
        base_pv += r.pv;
        base_macaulay += r.dv01 * 1e4;
    }

    double pv_up_par = 0.0, pv_dn_par = 0.0;
    for (int i = 0; i < n_bonds; i++) {
        pv_up_par += price_bond_simd(&bonds[i], curve, -1, 1.0).pv;
        pv_dn_par += price_bond_simd(&bonds[i], curve, -1, -1.0).pv;
    }

    const double dy = 1e-4;
    *out_total_pv = base_pv;
    *out_eff_dur = (pv_dn_par - pv_up_par) / (2.0 * base_pv * dy);
    *out_eff_conv = (pv_dn_par + pv_up_par - 2.0 * base_pv) / (base_pv * dy * dy);
    (void)base_macaulay;

    for (int k = 0; k < NUM_TENORS; k++) {
        double up = 0.0, dn = 0.0;
        for (int i = 0; i < n_bonds; i++) {
            up += price_bond_simd(&bonds[i], curve, k, 1.0).pv;
            dn += price_bond_simd(&bonds[i], curve, k, -1.0).pv;
        }
        out_krd[k] = (dn - up) / (2.0 * base_pv * dy);
        out_krc[k] = (dn + up - 2.0 * base_pv) / (base_pv * dy * dy);
    }
}
