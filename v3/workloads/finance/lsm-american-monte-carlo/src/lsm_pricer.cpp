#include "lsm.hpp"
#include <math.h>
#include <string.h>

namespace lsm {

static inline double path_payoff_at(const ContractSpec &spec, const double *paths, int step, int p) {
    const int d = spec.n_assets;
    const int N = spec.n_paths;
    if (spec.payoff == PayoffKind::MaxCall) {
        double m = paths[static_cast<size_t>((step * d) * N + p)];
        for (int a = 1; a < d; ++a) {
            double v = paths[static_cast<size_t>((step * d + a) * N + p)];
            if (v > m) m = v;
        }
        return m > spec.strike ? (m - spec.strike) : 0.0;
    } else if (spec.payoff == PayoffKind::MinPut) {
        double m = paths[static_cast<size_t>((step * d) * N + p)];
        for (int a = 1; a < d; ++a) {
            double v = paths[static_cast<size_t>((step * d + a) * N + p)];
            if (v < m) m = v;
        }
        return spec.strike > m ? (spec.strike - m) : 0.0;
    } else {
        double sum = 0.0;
        for (int a = 0; a < d; ++a) {
            sum += paths[static_cast<size_t>((step * d + a) * N + p)];
        }
        double avg = sum / static_cast<double>(d);
        return avg > spec.strike ? (avg - spec.strike) : 0.0;
    }
}

PricingResult price_bermudan_lsm(
    const ContractSpec &spec,
    QrWorkspace &ws,
    double *paths,
    double *cashflow
) {
    PricingResult res;
    memset(&res, 0, sizeof(res));

    double L[MAX_ASSETS][MAX_ASSETS];
    if (!cholesky_factor(spec.n_assets, spec.corr, L)) {
        return res;
    }

    const int d = spec.n_assets;
    const int M = spec.n_steps;
    const int N = spec.n_paths;
    const double dt = spec.maturity / static_cast<double>(M);
    const double df_step = exp(-spec.rate * dt);
    const double df_mat  = exp(-spec.rate * spec.maturity);
    const double inv_k   = 1.0 / spec.strike;

    // Fitted regression coefficients per exercise date t = 0 .. M-2
    double policy_beta[MAX_STEPS][N_BASIS];
    uint8_t policy_valid[MAX_STEPS];
    memset(policy_beta, 0, sizeof(policy_beta));
    memset(policy_valid, 0, sizeof(policy_valid));

    // ------------------------------------------------------------------------
    // Pass 1: In-sample Longstaff-Schwartz backward induction
    // ------------------------------------------------------------------------
    simulate_correlated_gbm_paths(spec, L, spec.seed, paths);

    // Terminal payoffs at t = M-1 (and European baseline price)
    double euro_sum = 0.0;
    for (int p = 0; p < N; ++p) {
        double pay = path_payoff_at(spec, paths, M - 1, p);
        cashflow[p] = pay;
        euro_sum += pay;
    }
    res.european_price = (euro_sum / static_cast<double>(N)) * df_mat;

    // Backward induction from t = M-2 down to t = 0
    for (int step = M - 2; step >= 0; --step) {
        int n_itm = assemble_itm_design(spec, paths, step, cashflow, df_step, ws);

        // Discount every path's continuation cashflow one step back
        for (int p = 0; p < N; ++p) {
            cashflow[p] *= df_step;
        }

        if (n_itm > 0) {
            // Execute Wasm 3.0 exception-guarded Householder QR (falls back to Ridge on singular pivot!)
            int32_t used_fallback = wat_guarded_qr_solve(n_itm, N_BASIS);
            if (used_fallback != 0) {
                res.ridge_fallbacks += 1;
            }
            memcpy(policy_beta[step], ws.beta, sizeof(double) * N_BASIS);
            policy_valid[step] = 1;

            // Update optimal exercise decision on ITM paths
            for (int r = 0; r < n_itm; ++r) {
                double phi[N_BASIS];
                for (int c = 0; c < N_BASIS; ++c) {
                    phi[c] = ws.X_orig[static_cast<size_t>(c) * static_cast<size_t>(n_itm) + static_cast<size_t>(r)];
                }
                double cont_est = eval_continuation_simd(phi, ws.beta);
                if (cont_est < 0.0) cont_est = 0.0;
                if (ws.intr[r] > cont_est) {
                    cashflow[ws.itm_idx[r]] = ws.intr[r];
                }
            }
        }
    }

    // Discount t=0 (step 0 represents t_1 = dt) to t = 0
    double in_sum = 0.0;
    for (int p = 0; p < N; ++p) {
        in_sum += cashflow[p] * df_step;
    }
    res.in_sample_price = in_sum / static_cast<double>(N);

    // ------------------------------------------------------------------------
    // Pass 2: Independent Out-of-Sample Unbiased Lower-Bound Evaluation
    // Uses the frozen exercise boundary `policy_beta[step]` on fresh paths.
    // ------------------------------------------------------------------------
    simulate_correlated_gbm_paths(spec, L, spec.seed ^ 0xA5A5F0F012345678ULL, paths);

    double df_at_step[MAX_STEPS];
    for (int s = 0; s < M; ++s) {
        df_at_step[s] = exp(-spec.rate * dt * static_cast<double>(s + 1));
    }

    double oos_sum = 0.0;
    double oos_sq_sum = 0.0;
    double spot_t[MAX_ASSETS];
    double phi[N_BASIS];

    for (int p = 0; p < N; ++p) {
        double discounted_payoff = 0.0;
        bool exercised = false;

        for (int step = 0; step < M - 1; ++step) {
            if (!policy_valid[step]) continue;
            for (int a = 0; a < d; ++a) {
                spot_t[a] = paths[static_cast<size_t>((step * d + a) * N + p)];
            }
            double intr = path_payoff_at(spec, paths, step, p);
            if (intr > 0.0) {
                build_laguerre_basis_row(d, spot_t, inv_k, phi);
                double cont_est = eval_continuation_simd(phi, policy_beta[step]);
                if (cont_est < 0.0) cont_est = 0.0;
                if (intr > cont_est) {
                    discounted_payoff = intr * df_at_step[step];
                    res.exercise_hist[step] += 1;
                    res.total_exercises += 1;
                    exercised = true;
                    break;
                }
            }
        }

        if (!exercised) {
            double term_pay = path_payoff_at(spec, paths, M - 1, p);
            if (term_pay > 0.0) {
                discounted_payoff = term_pay * df_at_step[M - 1];
                res.exercise_hist[M - 1] += 1;
                res.total_exercises += 1;
            }
        }

        oos_sum += discounted_payoff;
        oos_sq_sum += discounted_payoff * discounted_payoff;
    }

    double mean = oos_sum / static_cast<double>(N);
    double var = (oos_sq_sum / static_cast<double>(N)) - mean * mean;
    if (var < 0.0) var = 0.0;

    res.out_of_sample_price = mean;
    res.std_error = sqrt(var / static_cast<double>(N));
    res.early_exercise_premium = mean - res.european_price;
    return res;
}

} // namespace lsm
