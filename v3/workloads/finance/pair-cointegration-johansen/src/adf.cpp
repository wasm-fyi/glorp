#include "coint.hpp"
#include "glorp_shim.h"
#include <math.h>

AdfResult run_adf_test(const double *series, int n, int max_lags, bool with_trend) {
    AdfResult best{0, 0.0, 0.0, 0.0, 1e30, false};

    double dy[MAX_OBS];
    for (int t = 1; t < n; t++) {
        dy[t] = series[t] - series[t - 1];
    }

    int start_t = max_lags + 1;
    int T_eff = n - start_t;
    if (T_eff < 16) return best;

    double y_dep[MAX_OBS];
    for (int i = 0; i < T_eff; i++) {
        y_dep[i] = dy[start_t + i];
    }

    for (int p = 0; p <= max_lags; p++) {
        int ncols = 2 + (with_trend ? 1 : 0) + p; /* [y_{t-1}, 1, (t), dy_{t-1}..dy_{t-p}] */
        Matrix X = mat_alloc(T_eff, ncols);
        for (int i = 0; i < T_eff; i++) {
            int t = start_t + i;
            X.at(i, 0) = series[t - 1];
            X.at(i, 1) = 1.0;
            int col = 2;
            if (with_trend) {
                X.at(i, col++) = (double)i;
            }
            for (int k = 1; k <= p; k++) {
                X.at(i, col++) = dy[t - k];
            }
        }

        double beta[16] = {0};
        double resid[MAX_OBS];
        double se_gamma = 1.0;
        if (!solve_ols(X, y_dep, beta, resid, &se_gamma)) continue;

        double rss = 0.0;
        for (int i = 0; i < T_eff; i++) rss += resid[i] * resid[i];
        double sigma2 = rss / (double)T_eff;
        double aic = log(sigma2 > 1e-18 ? sigma2 : 1e-18) + (2.0 * (double)ncols) / (double)T_eff;

        if (aic < best.aic) {
            double gamma = beta[0];
            double t_stat = gamma / se_gamma;
            double crit_5pct = with_trend ? -3.41 : -2.86;
            double hl = 0.0;
            if (gamma < -1e-6 && gamma > -1.0) {
                hl = -log(2.0) / log(1.0 + gamma);
            }
            best.best_lag = p;
            best.t_stat = t_stat;
            best.gamma = gamma;
            best.half_life = hl;
            best.aic = aic;
            best.stationary_5pct = (t_stat < crit_5pct);
        }
    }
    return best;
}

AdfResult run_engle_granger_pair(const double *y, const double *x, int n, int max_lags) {
    Matrix X = mat_alloc(n, 2);
    for (int t = 0; t < n; t++) {
        X.at(t, 0) = x[t];
        X.at(t, 1) = 1.0;
    }
    double beta[4] = {0};
    double spread[MAX_OBS];
    solve_ols(X, y, beta, spread, nullptr);

    AdfResult res = run_adf_test(spread, n, max_lags, false);
    /* Engle-Granger 5% MacKinnon critical value for 2 variables (~ -3.34) */
    res.stationary_5pct = (res.t_stat < -3.34);
    return res;
}
