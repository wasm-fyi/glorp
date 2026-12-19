#include "oas_lattice.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace glorp::mbs {

static inline double zero_rate(const YieldCurve &c, double t_years, double shift_bps) {
    double shift = shift_bps * 1e-4;
    if (t_years <= 1e-6) return c.r_short + shift;
    double x = t_years / c.slope_tau;
    double factor = (1.0 - exp(-x)) / x;
    return c.r_long + (c.r_short - c.r_long) * factor + shift;
}

void build_calibrated_lattice(const YieldCurve &curve, double shift_bps, LatticeModel &lat) {
    const int N = LatticeModel::LATTICE_STEPS;
    const double dt = 30.0 / static_cast<double>(N); // 0.25 years per step (quarterly)
    lat.steps = N;
    lat.dt = dt;

    memset(lat.short_rate, 0, sizeof(lat.short_rate));
    memset(lat.par_10y_rate, 0, sizeof(lat.par_10y_rate));

    for (int t = 0; t <= N; t++) {
        double ty = static_cast<double>(t) * dt;
        double zr = zero_rate(curve, ty, shift_bps);
        lat.df_mkt[t] = exp(-zr * ty);
    }

    // Forward induction calibrating Ho-Lee / BDT median drift theta[t] to match df_mkt[t+1]
    double *ad_curr = static_cast<double *>(glorp_malloc(static_cast<size_t>(N + 2) * sizeof(double)));
    double *ad_next = static_cast<double *>(glorp_malloc(static_cast<size_t>(N + 2) * sizeof(double)));
    memset(ad_curr, 0, static_cast<size_t>(N + 2) * sizeof(double));
    memset(ad_next, 0, static_cast<size_t>(N + 2) * sizeof(double));
    ad_curr[0] = 1.0;

    double sqrt_dt = sqrt(dt);
    double vol_step = curve.sigma * sqrt_dt;

    for (int t = 0; t < N; t++) {
        double target_df = lat.df_mkt[t + 1];
        double r0 = zero_rate(curve, (static_cast<double>(t) + 0.5) * dt, shift_bps);
        if (r0 < 0.002) r0 = 0.002;

        // Newton-Raphson calibration of log-rate level m so sum(ad[j] * exp(-r[j]*dt)) == target_df
        double m = log(r0);
        double damp = exp(-curve.mean_rev * static_cast<double>(t) * dt);
        double step_sig = vol_step * (0.45 + 0.55 * damp) / r0;
        if (step_sig > 0.35) step_sig = 0.35;

        for (int iter = 0; iter < 14; iter++) {
            double pv = 0.0;
            double dpv = 0.0;
            for (int j = 0; j <= t; j++) {
                double z = static_cast<double>(2 * j - t);
                double r_tj = exp(m + z * step_sig);
                if (r_tj > 0.40) r_tj = 0.40;
                double disc = exp(-r_tj * dt);
                double w = ad_curr[j] * disc;
                pv += w;
                dpv -= w * r_tj * dt;
            }
            double err = pv - target_df;
            if (fabs(err) < 1e-11) break;
            if (fabs(dpv) > 1e-14) {
                double dm = err / dpv;
                if (dm > 0.5) dm = 0.5;
                if (dm < -0.5) dm = -0.5;
                m -= dm;
            }
        }

        // Fill lattice short rates and approximate 10y mortgage par rate at each node
        double term_spread = curve.r_long - zero_rate(curve, 0.25, shift_bps);
        for (int j = 0; j <= t; j++) {
            double z = static_cast<double>(2 * j - t);
            double r_tj = exp(m + z * step_sig);
            if (r_tj > 0.40) r_tj = 0.40;
            lat.short_rate[t][j] = r_tj;
            // Effective 10y par mortgage rate = blended short rate + term premia + primary-secondary spread (1.45%)
            double r10 = 0.58 * r_tj + 0.42 * (curve.r_long + shift_bps * 1e-4) + 0.15 * term_spread + 0.0145;
            if (r10 < 0.018) r10 = 0.018;
            lat.par_10y_rate[t][j] = r10;
        }

        // Advance Arrow-Debreu state prices
        memset(ad_next, 0, static_cast<size_t>(t + 3) * sizeof(double));
        for (int j = 0; j <= t; j++) {
            double d = exp(-lat.short_rate[t][j] * dt) * 0.5 * ad_curr[j];
            ad_next[j] += d;
            ad_next[j + 1] += d;
        }
        memcpy(ad_curr, ad_next, static_cast<size_t>(t + 2) * sizeof(double));
    }
    glorp_free(ad_curr);
    glorp_free(ad_next);
}

double price_mbs_lattice(const PoolSpec &spec, const LatticeModel &lat, double oas_bps,
                         double *out_wal) {
    // Map WAM (months) into quarterly lattice steps
    int steps = (spec.wam + 2) / 3;
    if (steps > lat.steps) steps = lat.steps;
    if (steps <= 0) return 0.0;

    const double dt = lat.dt; // 0.25 yr (3 months)
    const double s = oas_bps * 1e-4;
    const double r_q = spec.wac * dt;
    const double pt_q = spec.pass_through * dt;

    // Precompute scheduled balance & payment trajectory (deterministic amortization)
    double *sched_bal = static_cast<double *>(glorp_malloc(static_cast<size_t>(steps + 1) * sizeof(double)));
    double *sched_pmt = static_cast<double *>(glorp_malloc(static_cast<size_t>(steps + 1) * sizeof(double)));

    double b = spec.orig_balance;
    sched_bal[0] = b;
    for (int t = 0; t < steps; t++) {
        int rem = steps - t;
        double pf = pow(1.0 + r_q, static_cast<double>(rem));
        double pmt = (r_q > 1e-12) ? (b * r_q * pf / (pf - 1.0)) : (b / static_cast<double>(rem));
        sched_pmt[t] = pmt;
        double prin = pmt - b * r_q;
        if (prin < 0.0) prin = 0.0;
        if (prin > b) prin = b;
        b -= prin;
        if (b < 0.0) b = 0.0;
        sched_bal[t + 1] = b;
    }

    // Track expected remaining survival factor & cashflow valuation on the binomial tree
    // Using forward survival probabilities + backward induction in SIMD128 (2 f64 lanes)
    double *surv = static_cast<double *>(glorp_malloc(static_cast<size_t>(steps + 1) * sizeof(double)));
    double *surv_next = static_cast<double *>(glorp_malloc(static_cast<size_t>(steps + 1) * sizeof(double)));
    double *val = static_cast<double *>(glorp_malloc(static_cast<size_t>(steps + 2) * sizeof(double)));
    double *val_next = static_cast<double *>(glorp_malloc(static_cast<size_t>(steps + 2) * sizeof(double)));

    memset(surv, 0, static_cast<size_t>(steps + 1) * sizeof(double));
    memset(val, 0, static_cast<size_t>(steps + 2) * sizeof(double));
    surv[0] = 1.0;

    // Forward pass: accumulate state survival factors and expected WAL
    double *node_cf = static_cast<double *>(
        glorp_malloc(static_cast<size_t>(steps) * static_cast<size_t>(steps + 1) * sizeof(double))
    );
    const int stride = steps + 1;
    double expected_prin_time = 0.0;
    double expected_prin_sum = 0.0;

    for (int t = 0; t < steps; t++) {
        int age_months = spec.wala + t * 3 + 2;
        double sb = sched_bal[t];
        double sp = sched_pmt[t] - sb * r_q;
        if (sp < 0.0) sp = 0.0;
        if (sp > sb) sp = sb;
        double inv_int = sb * pt_q;
        double rem_after = sb - sp;

        memset(surv_next, 0, static_cast<size_t>(t + 2) * sizeof(double));

        for (int j = 0; j <= t; j++) {
            double prob_node = surv[j];
            if (prob_node <= 1e-15) {
                node_cf[t * stride + j] = 0.0;
                continue;
            }
            // Pool factor at node approximates burnout from average survival
            double pf_node = (sb / spec.orig_balance);
            double cpr = refi_cpr(age_months, spec.wac, lat.par_10y_rate[t][j], pf_node, spec);
            double smq = 1.0 - pow(1.0 - cpr, dt); // quarterly prepayment rate
            double prepay = (t == steps - 1) ? rem_after : (rem_after * smq);
            double prin = sp + prepay;
            double cf = inv_int + prin;
            node_cf[t * stride + j] = cf;

            double yr = static_cast<double>(t + 1) * dt;
            expected_prin_time += prob_node * prin * yr;
            expected_prin_sum += prob_node * prin;

            double retain = (t == steps - 1) ? 0.0 : (1.0 - smq);
            surv_next[j] += 0.5 * prob_node * retain;
            surv_next[j + 1] += 0.5 * prob_node * retain;
        }
        memcpy(surv, surv_next, static_cast<size_t>(t + 2) * sizeof(double));
    }

    if (out_wal) {
        *out_wal = (expected_prin_sum > 1e-12) ? (expected_prin_time / expected_prin_sum) : 0.0;
    }

    // Backward induction across the lattice with SIMD128 f64x2 vectorized discounting
    const v128_t v_half = wasm_f64x2_splat(0.5);
    const v128_t v_neg_dt = wasm_f64x2_splat(-dt);
    const v128_t v_spread = wasm_f64x2_splat(s);

    for (int t = steps - 1; t >= 0; t--) {
        int age_months = spec.wala + t * 3 + 2;
        double pf_node = sched_bal[t] / spec.orig_balance;

        int j = 0;
        for (; j + 1 <= t; j += 2) {
            v128_t v_up = wasm_v128_load(&val[j + 1]);
            v128_t v_dn = wasm_v128_load(&val[j]);
            v128_t v_cont_raw = wasm_f64x2_mul(v_half, wasm_f64x2_add(v_up, v_dn));

            double cpr0 = refi_cpr(age_months, spec.wac, lat.par_10y_rate[t][j], pf_node, spec);
            double cpr1 = refi_cpr(age_months, spec.wac, lat.par_10y_rate[t][j + 1], pf_node, spec);
            double ret0 = (t == steps - 1) ? 0.0 : pow(1.0 - cpr0, dt);
            double ret1 = (t == steps - 1) ? 0.0 : pow(1.0 - cpr1, dt);
            v128_t v_ret = wasm_f64x2_make(ret0, ret1);

            v128_t v_r = wasm_v128_load(&lat.short_rate[t][j]);
            v128_t v_exp_arg = wasm_f64x2_mul(wasm_f64x2_add(v_r, v_spread), v_neg_dt);
            double df0 = exp(wasm_f64x2_extract_lane(v_exp_arg, 0));
            double df1 = exp(wasm_f64x2_extract_lane(v_exp_arg, 1));
            v128_t v_df = wasm_f64x2_make(df0, df1);

            v128_t v_cf = wasm_v128_load(&node_cf[t * stride + j]);
            v128_t v_total = wasm_f64x2_add(v_cf, wasm_f64x2_mul(v_cont_raw, v_ret));
            v128_t v_res = wasm_f64x2_mul(v_total, v_df);
            wasm_v128_store(&val_next[j], v_res);
        }
        for (; j <= t; j++) {
            double cont = 0.5 * (val[j] + val[j + 1]);
            double cpr = refi_cpr(age_months, spec.wac, lat.par_10y_rate[t][j], pf_node, spec);
            double ret = (t == steps - 1) ? 0.0 : pow(1.0 - cpr, dt);
            double df = exp(-(lat.short_rate[t][j] + s) * dt);
            val_next[j] = (node_cf[t * stride + j] + cont * ret) * df;
        }
        memcpy(val, val_next, static_cast<size_t>(t + 1) * sizeof(double));
    }

    double result = val[0];
    glorp_free(sched_bal);
    glorp_free(sched_pmt);
    glorp_free(surv);
    glorp_free(surv_next);
    glorp_free(val);
    glorp_free(val_next);
    glorp_free(node_cf);
    return result;
}

OASResult solve_oas_and_risk(const PoolSpec &spec, const YieldCurve &curve, double market_price) {
    LatticeModel *lat_base = static_cast<LatticeModel *>(glorp_malloc(sizeof(LatticeModel)));
    build_calibrated_lattice(curve, 0.0, *lat_base);

    // Bracket + Brent/bisection-secant solver for OAS in [-300, +600] bps
    double lo = -300.0;
    double hi = 600.0;
    double wal = 0.0;
    double f_lo = price_mbs_lattice(spec, *lat_base, lo, &wal) - market_price;
    double f_hi = price_mbs_lattice(spec, *lat_base, hi, &wal) - market_price;

    // Expand bracket if needed
    if (f_lo < 0.0) {
        lo = -800.0;
        f_lo = price_mbs_lattice(spec, *lat_base, lo, &wal) - market_price;
    }
    if (f_hi > 0.0) {
        hi = 1200.0;
        f_hi = price_mbs_lattice(spec, *lat_base, hi, &wal) - market_price;
    }

    double mid = 0.5 * (lo + hi);
    double f_mid = 0.0;
    int iters = 0;

    if (f_lo * f_hi <= 0.0) {
        for (int it = 0; it < 42; it++) {
            iters = it + 1;
            // Secant step safeguarded by bisection
            double denom = f_hi - f_lo;
            double cand = (fabs(denom) > 1e-12) ? (hi - f_hi * (hi - lo) / denom) : 0.5 * (lo + hi);
            if (cand <= lo + 0.05 * (hi - lo) || cand >= hi - 0.05 * (hi - lo)) {
                cand = 0.5 * (lo + hi);
            }
            mid = cand;
            f_mid = price_mbs_lattice(spec, *lat_base, mid, &wal) - market_price;
            if (fabs(f_mid) < 1e-7 || (hi - lo) < 1e-6) break;
            if (f_lo * f_mid <= 0.0) {
                hi = mid;
                f_hi = f_mid;
            } else {
                lo = mid;
                f_lo = f_mid;
            }
        }
    }

    double p0 = price_mbs_lattice(spec, *lat_base, mid, &wal);

    // Parallel curve shifts (+/- 25 bps) for Effective Duration & Effective Convexity
    const double dy = 0.0025; // 25 bps
    LatticeModel *lat_up = static_cast<LatticeModel *>(glorp_malloc(sizeof(LatticeModel)));
    LatticeModel *lat_dn = static_cast<LatticeModel *>(glorp_malloc(sizeof(LatticeModel)));
    build_calibrated_lattice(curve, 25.0, *lat_up);
    build_calibrated_lattice(curve, -25.0, *lat_dn);

    double p_up = price_mbs_lattice(spec, *lat_up, mid, nullptr);
    double p_dn = price_mbs_lattice(spec, *lat_dn, mid, nullptr);

    double eff_dur = (p_dn - p_up) / (2.0 * p0 * dy);
    double eff_conv = (p_up + p_dn - 2.0 * p0) / (p0 * dy * dy);

    glorp_free(lat_base);
    glorp_free(lat_up);
    glorp_free(lat_dn);
    return OASResult{mid, p0, eff_dur, eff_conv, wal, iters};
}

} // namespace glorp::mbs
