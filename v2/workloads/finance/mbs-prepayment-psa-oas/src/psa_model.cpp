#include "psa_model.hpp"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

namespace glorp::mbs {

// Monthly seasonal multipliers (Jan..Dec, centered at 1.0)
static constexpr double SEASONALITY[12] = {
    0.84, 0.88, 0.96, 1.04, 1.12, 1.16,
    1.14, 1.10, 1.02, 0.94, 0.92, 0.88
};

double psa_cpr(int loan_age_month, double psa_speed) {
    if (loan_age_month <= 0) return 0.0;
    double ramp = (loan_age_month < 30) ? (static_cast<double>(loan_age_month) / 30.0) : 1.0;
    double cpr = 0.06 * ramp * (psa_speed * 0.01);
    if (cpr < 0.0) cpr = 0.0;
    if (cpr > 0.95) cpr = 0.95;
    return cpr;
}

double refi_cpr(int loan_age_month, double wac, double market_mtg_rate,
                double pool_factor, const PoolSpec &spec) {
    double base = psa_cpr(loan_age_month, spec.psa_speed);
    if (spec.refi_sensitivity <= 0.0) return base;

    // Richard & Roll style arctangent refinancing S-curve
    double incentive_bps = (wac - market_mtg_rate) * 10000.0;
    double s_curve = 0.5 + atan((incentive_bps - 35.0) * 0.025) / M_PI;
    double refi_add = spec.refi_sensitivity * 0.38 * s_curve;

    // Burnout attenuates refinancing once the responsive borrowers have already prepaid
    double pf = pool_factor < 0.02 ? 0.02 : (pool_factor > 1.0 ? 1.0 : pool_factor);
    double burnout = pow(pf, spec.burnout_alpha);

    int moy = (loan_age_month - 1) % 12;
    if (moy < 0) moy += 12;
    double cpr = (base + refi_add * burnout) * SEASONALITY[moy];
    if (cpr < 0.002) cpr = 0.002;
    if (cpr > 0.85) cpr = 0.85;
    return cpr;
}

double cpr_to_smm(double cpr) {
    if (cpr <= 0.0) return 0.0;
    if (cpr >= 1.0) return 1.0;
    return 1.0 - pow(1.0 - cpr, 1.0 / 12.0);
}

void project_cashflows(const PoolSpec &spec, double market_mtg_rate, CashflowSchedule &out) {
    // Exercise bulk-memory memset for zeroing schedule buffers
    memset(&out, 0, sizeof(CashflowSchedule));

    int n = spec.wam;
    if (n > MAX_MONTHS) n = MAX_MONTHS;
    if (n <= 0) return;
    out.num_months = n;

    double bal = spec.orig_balance;
    double r_m = spec.wac / 12.0;
    double pt_m = spec.pass_through / 12.0;

    // Initial scheduled payment factor based on current balance and remaining WAM
    double pow_factor = pow(1.0 + r_m, static_cast<double>(n));
    double sched_pmt = (r_m > 1e-12) ? (bal * r_m * pow_factor / (pow_factor - 1.0))
                                     : (bal / static_cast<double>(n));

    double weighted_prin_time = 0.0;
    double tot_prin = 0.0;
    double tot_int = 0.0;

    for (int t = 0; t < n; t++) {
        if (bal <= 1e-12) break;

        int age = spec.wala + t + 1;
        double pool_factor = bal / spec.orig_balance;

        double cpr = refi_cpr(age, spec.wac, market_mtg_rate, pool_factor, spec);
        double smm = cpr_to_smm(cpr);

        double gross_int = bal * r_m;
        double inv_int = bal * pt_m;

        // Scale scheduled payment by remaining non-prepaid survival factor
        double sched_prin = sched_pmt - gross_int;
        if (sched_prin < 0.0) sched_prin = 0.0;
        if (sched_prin > bal) sched_prin = bal;

        double rem_after_sched = bal - sched_prin;
        double prepay = (t == n - 1) ? rem_after_sched : (rem_after_sched * smm);
        double total_prin = sched_prin + prepay;

        bal -= total_prin;
        if (bal < 1e-12) bal = 0.0;

        // Update next month's level payment on surviving pool balance
        int rem_m = n - t - 1;
        if (rem_m > 0 && bal > 0.0) {
            double pf_next = pow(1.0 + r_m, static_cast<double>(rem_m));
            sched_pmt = (r_m > 1e-12) ? (bal * r_m * pf_next / (pf_next - 1.0))
                                      : (bal / static_cast<double>(rem_m));
        }

        out.interest[t] = inv_int;
        out.sched_principal[t] = sched_prin;
        out.prepay_principal[t] = prepay;
        out.total_cf[t] = inv_int + total_prin;
        out.end_balance[t] = bal;

        double yr = static_cast<double>(t + 1) / 12.0;
        weighted_prin_time += total_prin * yr;
        tot_prin += total_prin;
        tot_int += inv_int;
    }

    out.total_principal = tot_prin;
    out.total_interest = tot_int;
    out.wal_years = (tot_prin > 1e-12) ? (weighted_prin_time / tot_prin) : 0.0;
}

double discount_schedule_simd(const CashflowSchedule &sched, const double *spot_rates, double oas_bps) {
    const double s = oas_bps * 1e-4;
    const v128_t v_spread = wasm_f64x2_splat(s);
    const v128_t v_one = wasm_f64x2_splat(1.0);
    const v128_t v_twelfth = wasm_f64x2_splat(1.0 / 12.0);
    v128_t v_pv = wasm_f64x2_splat(0.0);

    int n = sched.num_months;
    int t = 0;
    for (; t + 1 < n; t += 2) {
        v128_t v_cf = wasm_v128_load(&sched.total_cf[t]);
        v128_t v_r = wasm_v128_load(&spot_rates[t]);
        v128_t v_rs = wasm_f64x2_add(v_r, v_spread);
        v128_t v_base = wasm_f64x2_add(v_one, wasm_f64x2_mul(v_rs, v_twelfth));

        double b0 = wasm_f64x2_extract_lane(v_base, 0);
        double b1 = wasm_f64x2_extract_lane(v_base, 1);
        double df0 = pow(b0, -static_cast<double>(t + 1));
        double df1 = pow(b1, -static_cast<double>(t + 2));
        v128_t v_df = wasm_f64x2_make(df0, df1);

        v_pv = wasm_f64x2_add(v_pv, wasm_f64x2_mul(v_cf, v_df));
    }

    double pv = wasm_f64x2_extract_lane(v_pv, 0) + wasm_f64x2_extract_lane(v_pv, 1);
    for (; t < n; t++) {
        double df = pow(1.0 + (spot_rates[t] + s) / 12.0, -static_cast<double>(t + 1));
        pv += sched.total_cf[t] * df;
    }
    return pv;
}

} // namespace glorp::mbs
