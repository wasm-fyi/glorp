#include "bdt.hpp"
#include "math.h"
#include "string.h"
#include <wasm_simd128.h>

int32_t sat_i32(double x) {
    return static_cast<int32_t>(x);
}

double BdtLattice::rate_at(int i, int j) const {
    /* Recombining lognormal short rate: r_{i,j} = U_i * exp(2 * sigma_i * sqrt(dt) * (j - i/2)) */
    double exponent = 2.0 * sigma[i] * sqrt(dt) * (static_cast<double>(j) - 0.5 * static_cast<double>(i));
    return u_median[i] * exp(exponent);
}

void BdtLattice::calibrate() {
    /* Forward induction using Arrow-Debreu state prices Q[i][j] */
    double q_curr[MAX_STEPS + 2];
    double q_next[MAX_STEPS + 2];
    memset(q_curr, 0, sizeof(q_curr));
    q_curr[0] = 1.0;

    for (int i = 0; i <= n_steps; i++) {
        disc_factors[i] = exp(-zero_rates[i] * (static_cast<double>(i) * dt));
    }

    for (int i = 0; i < n_steps; i++) {
        double target_p = disc_factors[i + 1];
        double sig_sqrt_dt = 2.0 * sigma[i] * sqrt(dt);
        double u = (i == 0) ? zero_rates[1] : u_median[i - 1];
        if (u < 0.002) u = 0.02;

        /* Precompute exp factors exp(2*sigma_i*sqrt(dt)*(j - i/2)) */
        double e_fac[MAX_STEPS + 1];
        for (int j = 0; j <= i; j++) {
            e_fac[j] = exp(sig_sqrt_dt * (static_cast<double>(j) - 0.5 * static_cast<double>(i)));
        }

        /* Newton-Raphson for median rate U_i matching P(0, (i+1)*dt) */
        for (int iter = 0; iter < 24; iter++) {
            double f = 0.0;
            double df = 0.0;
            for (int j = 0; j <= i; j++) {
                double r_ij = u * e_fac[j];
                double d_ij = exp(-r_ij * dt);
                double term = q_curr[j] * d_ij;
                f += term;
                df -= term * dt * e_fac[j];
            }
            double err = f - target_p;
            if (fabs(err) < 1e-12) break;
            double step_u = err / df;
            u -= step_u;
            if (u < 1e-5) u = 1e-5;
            if (u > 0.50) u = 0.50;
        }
        u_median[i] = u;

        /* Propagate Arrow-Debreu state prices to step i+1 */
        memset(q_next, 0, sizeof(q_next));
        for (int j = 0; j <= i; j++) {
            double r_ij = u * e_fac[j];
            double disc = 0.5 * exp(-r_ij * dt);
            q_next[j] += q_curr[j] * disc;
            q_next[j + 1] += q_curr[j] * disc;
        }
        memcpy(q_curr, q_next, sizeof(double) * static_cast<size_t>(i + 2));
    }
}

static double call_cap_at_step(const CallableBond &bond, int step) {
    double cap = 1e18;
    for (int c = 0; c < bond.n_calls; c++) {
        if (step >= bond.calls[c].step && bond.calls[c].call_price < cap) {
            cap = bond.calls[c].call_price;
        }
    }
    return cap;
}

static double put_floor_at_step(const CallableBond &bond, int step) {
    double flr = 0.0;
    for (int p = 0; p < bond.n_puts; p++) {
        if (step >= bond.puts[p].step && bond.puts[p].put_price > flr) {
            flr = bond.puts[p].put_price;
        }
    }
    return flr;
}

double BdtLattice::price_bond(const CallableBond &bond, double oas_spread) const {
    const int m = bond.maturity_steps;
    const int step_per_cpn = (bond.freq == 4) ? 1 : 2; /* dt=0.25y */
    const double cpn = bond.par * (bond.coupon_rate / static_cast<double>(bond.freq));

    double v_curr[MAX_STEPS + 2];
    double v_prev[MAX_STEPS + 2];
    memset(v_curr, 0, sizeof(v_curr));
    memset(v_prev, 0, sizeof(v_prev));

    /* Terminal payoff at maturity */
    for (int j = 0; j <= m; j++) {
        v_curr[j] = bond.par + cpn;
    }

    const v128_t v_half = wasm_f64x2_splat(0.5);

    /* Backward induction with relaxed-SIMD paired discounting & embedded option clamping */
    for (int i = m - 1; i >= 0; i--) {
        double step_cpn = (i > 0 && (i % step_per_cpn) == 0) ? cpn : 0.0;
        double call_cap = (i > 0) ? call_cap_at_step(bond, i) : 1e18;
        double put_flr = (i > 0) ? put_floor_at_step(bond, i) : 0.0;

        v128_t v_cpn = wasm_f64x2_splat(step_cpn);
        v128_t v_cap = wasm_f64x2_splat(call_cap + step_cpn);
        v128_t v_flr = wasm_f64x2_splat(put_flr + step_cpn);

        int j = 0;
        for (; j + 1 <= i; j += 2) {
            double r0 = rate_at(i, j) + oas_spread;
            double r1 = rate_at(i, j + 1) + oas_spread;
            double d0 = exp(-r0 * dt);
            double d1 = exp(-r1 * dt);

            double avg0 = v_curr[j] + v_curr[j + 1];
            double avg1 = v_curr[j + 1] + v_curr[j + 2];

            v128_t v_avg = wasm_f64x2_make(avg0, avg1);
            v128_t v_disc = wasm_f64x2_mul(v_half, wasm_f64x2_make(d0, d1));
            v128_t cont = wasm_f64x2_relaxed_madd(v_avg, v_disc, v_cpn);

            /* Issuer calls if clean continuation > call_cap; holder puts if < put_flr */
            cont = wasm_f64x2_relaxed_min(cont, v_cap);
            cont = wasm_f64x2_relaxed_max(cont, v_flr);
            wasm_v128_store(&v_prev[j], cont);
        }
        for (; j <= i; j++) {
            double r = rate_at(i, j) + oas_spread;
            double d = exp(-r * dt);
            double cont = 0.5 * (v_curr[j] + v_curr[j + 1]) * d + step_cpn;
            if (cont > call_cap + step_cpn) cont = call_cap + step_cpn;
            if (cont < put_flr + step_cpn) cont = put_flr + step_cpn;
            v_prev[j] = cont;
        }
        memcpy(v_curr, v_prev, sizeof(double) * static_cast<size_t>(i + 1));
    }

    return v_curr[0];
}
