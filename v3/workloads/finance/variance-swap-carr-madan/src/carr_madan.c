#include "carr_madan.h"
#include "glorp_shim.h"
#include "math.h"
#include <wasm_simd128.h>

/* Abramowitz & Stegun 7.1.26 rational approximation for standard normal CDF. */
double bs_norm_cdf(double x) {
    double sign = 1.0;
    if (x < 0.0) {
        sign = -1.0;
        x = -x;
    }
    double z = x * 0.70710678118654752440; /* x / sqrt(2) */
    double t = 1.0 / (1.0 + 0.3275911 * z);
    double poly = ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t
                    - 0.284496736) * t + 0.254829592) * t;
    double erf_val = 1.0 - poly * exp(-z * z);
    return 0.5 * (1.0 + sign * erf_val);
}

void build_option_strip(ExpirySurface *surf, double min_m, double max_m) {
    int32_t n = surf->num_strikes;
    if (n < 8) n = 8;
    if (n > MAX_STRIKES) n = MAX_STRIKES;
    surf->num_strikes = n;

    double T = surf->tte_years;
    double sqrtT = sqrt(T);
    double fwd = surf->spot * exp((surf->rate - surf->div_yield) * T);
    double df = exp(-surf->rate * T);

    for (int32_t i = 0; i < n; i++) {
        double frac = (double)i / (double)(n - 1);
        double K = fwd * (min_m + (max_m - min_m) * frac);
        double log_m = log(K / fwd);
        double z = log_m / sqrtT;
        double sigma = surf->atm_vol
                     + surf->skew * z
                     + surf->convexity * (z * z)
                     + surf->wing * sqrt(z * z + 0.04) - surf->wing * 0.2;
        if (sigma < 0.04) sigma = 0.04;
        if (sigma > 2.50) sigma = 2.50;

        double vol_sqrtT = sigma * sqrtT;
        double d1 = (-log_m + 0.5 * sigma * sigma * T) / vol_sqrtT;
        double d2 = d1 - vol_sqrtT;
        double nd1 = bs_norm_cdf(d1);
        double nd2 = bs_norm_cdf(d2);

        double call_px = df * (fwd * nd1 - K * nd2);
        double put_px = call_px - df * (fwd - K);
        if (call_px < 0.0) call_px = 0.0;
        if (put_px < 0.0) put_px = 0.0;

        surf->quotes[i].strike = K;
        surf->quotes[i].vol = sigma;
        surf->quotes[i].call_px = call_px;
        surf->quotes[i].put_px = put_px;
        surf->quotes[i].otm_q = 0.0;
        surf->quotes[i].weight = 0.0;
    }
}

VarianceSwapResult price_carr_madan_var_swap(const ExpirySurface *surf) {
    VarianceSwapResult res;
    int32_t n = surf->num_strikes;
    double T = surf->tte_years;
    double ert = exp(surf->rate * T);

    /* 1. Find ATM-ish strike K* minimizing |Call - Put| for forward extraction */
    int32_t best_idx = 0;
    double best_diff = 1e300;
    for (int32_t i = 0; i < n; i++) {
        double diff = fabs(surf->quotes[i].call_px - surf->quotes[i].put_px);
        if (diff < best_diff) {
            best_diff = diff;
            best_idx = i;
        }
    }

    double k_star = surf->quotes[best_idx].strike;
    double fwd = k_star + ert * (surf->quotes[best_idx].call_px - surf->quotes[best_idx].put_px);

    /* 2. K0 is highest listed strike <= fwd */
    int32_t k0_idx = 0;
    for (int32_t i = 0; i < n; i++) {
        if (surf->quotes[i].strike <= fwd) {
            k0_idx = i;
        }
    }
    double k0 = surf->quotes[k0_idx].strike;

    /* 3. Assemble OTM strip Q(K_i) and trapezoidal quadrature weights dK_i / K_i^2 */
    double weights[MAX_STRIKES];
    double otm_vals[MAX_STRIKES];
    int32_t active_cnt = 0;

    for (int32_t i = 0; i < n; i++) {
        double dk;
        if (i == 0) {
            dk = surf->quotes[1].strike - surf->quotes[0].strike;
        } else if (i == n - 1) {
            dk = surf->quotes[n - 1].strike - surf->quotes[n - 2].strike;
        } else {
            dk = 0.5 * (surf->quotes[i + 1].strike - surf->quotes[i - 1].strike);
        }

        double K = surf->quotes[i].strike;
        double q;
        if (i < k0_idx) {
            q = surf->quotes[i].put_px;
        } else if (i > k0_idx) {
            q = surf->quotes[i].call_px;
        } else {
            q = 0.5 * (surf->quotes[i].call_px + surf->quotes[i].put_px);
        }

        /* CBOE-style cutoff when far OTM wing drops below threshold */
        if (q > 1e-6) {
            active_cnt++;
        } else {
            q = 0.0;
        }

        weights[i] = dk / (K * K);
        otm_vals[i] = q;
    }

    /* 4. Vectorized trapezoidal Carr-Madan integral using Wasm 3.0 relaxed-simd FMA */
    v128_t acc = wasm_f64x2_splat(0.0);
    int32_t i = 0;
    for (; i + 1 < n; i += 2) {
        v128_t vw = wasm_v128_load(&weights[i]);
        v128_t vq = wasm_v128_load(&otm_vals[i]);
        acc = wasm_f64x2_relaxed_madd(vw, vq, acc);
    }

    double strip_sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
    if (i < n) {
        strip_sum += weights[i] * otm_vals[i];
    }

    double fwd_term = (fwd / k0 - 1.0);
    double fair_var = (2.0 / T) * ert * strip_sum - (1.0 / T) * (fwd_term * fwd_term);
    if (fair_var < 0.0) fair_var = 0.0;

    /* Discretization error check: compare against ATM-weighted theoretical log replication */
    double theo_var = surf->atm_vol * surf->atm_vol;
    double err_bps = fabs(sqrt(fair_var) - sqrt(theo_var)) * 10000.0;

    res.forward = fwd;
    res.k0 = k0;
    res.fair_var = fair_var;
    res.fair_vol = sqrt(fair_var);
    res.replication_err_bps = err_bps;
    res.active_otm_count = active_cnt;
    return res;
}

VixInterpResult compute_vix_30d(const ExpirySurface *near_surf, const ExpirySurface *next_surf) {
    VarianceSwapResult r1 = price_carr_madan_var_swap(near_surf);
    VarianceSwapResult r2 = price_carr_madan_var_swap(next_surf);

    double t1 = near_surf->tte_years;
    double t2 = next_surf->tte_years;
    double n_t1 = t1 * 525600.0;
    double n_t2 = t2 * 525600.0;
    double n_30 = 30.0 * 1440.0;
    double n_365 = 365.0 * 1440.0;

    double w1 = (n_t2 - n_30) / (n_t2 - n_t1);
    double w2 = (n_30 - n_t1) / (n_t2 - n_t1);
    double var_30 = (t1 * r1.fair_var * w1 + t2 * r2.fair_var * w2) * (n_365 / n_30);
    if (var_30 < 0.0) var_30 = 0.0;

    /* 30-to-60 day forward variance rate implied between near and next terms */
    double fwd_var = (t2 * r2.fair_var - t1 * r1.fair_var) / (t2 - t1);
    if (fwd_var < 0.0) fwd_var = 0.0;

    VixInterpResult out;
    out.vix_30d = 100.0 * sqrt(var_30);
    out.near_vol = r1.fair_vol * 100.0;
    out.next_vol = r2.fair_vol * 100.0;
    out.fwd_var_30_60 = 100.0 * sqrt(fwd_var);
    return out;
}

double evaluate_log_contract_hedge(const ExpirySurface *surf, const VarianceSwapResult *vs, double s_terminal) {
    /* Static replication payoff at T: -2/T * [ln(S_T/F) - (S_T/F - 1)] vs OTM strip intrinsic */
    int32_t n = surf->num_strikes;
    double T = surf->tte_years;
    double fwd = vs->forward;
    double k0 = vs->k0;

    double strip_payoff = 0.0;
    int32_t k0_idx = 0;
    for (int32_t i = 0; i < n; i++) {
        if (surf->quotes[i].strike <= fwd) k0_idx = i;
    }

    for (int32_t i = 0; i < n; i++) {
        double dk;
        if (i == 0) dk = surf->quotes[1].strike - surf->quotes[0].strike;
        else if (i == n - 1) dk = surf->quotes[n - 1].strike - surf->quotes[n - 2].strike;
        else dk = 0.5 * (surf->quotes[i + 1].strike - surf->quotes[i - 1].strike);

        double K = surf->quotes[i].strike;
        double intrinsic;
        if (i < k0_idx) {
            intrinsic = (K > s_terminal) ? (K - s_terminal) : 0.0;
        } else if (i > k0_idx) {
            intrinsic = (s_terminal > K) ? (s_terminal - K) : 0.0;
        } else {
            double c_i = (s_terminal > K) ? (s_terminal - K) : 0.0;
            double p_i = (K > s_terminal) ? (K - s_terminal) : 0.0;
            intrinsic = 0.5 * (c_i + p_i);
        }
        strip_payoff += (dk / (K * K)) * intrinsic;
    }

    double rep_log = (2.0 / T) * (strip_payoff - (s_terminal - k0) / k0);
    double exact_log = -(2.0 / T) * log(s_terminal / k0);
    return fabs(rep_log - exact_log);
}
