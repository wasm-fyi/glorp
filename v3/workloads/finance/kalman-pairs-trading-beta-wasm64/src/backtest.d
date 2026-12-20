module backtest;

import math_mvp;
import kalman;

extern (C) @nogc nothrow:

struct PairSummary {
    double final_alpha;
    double final_beta;
    double beta_rmse;
    double total_pnl;
    double max_drawdown;
    double sharpe_proxy;
    uint trades;
    ulong state_hash;
}

private ulong fnv_mix(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

private ulong quant(double x, double scale) {
    double s = x * scale;
    long r = s >= 0.0 ? cast(long)(s + 0.5) : cast(long)(s - 0.5);
    return cast(ulong)r;
}

PairSummary simulate_kalman_pair(uint pair_idx, ulong seed) {
    ulong rng = seed ^ (cast(ulong)pair_idx * 0x9e3779b97f4a7c15UL);

    enum uint NUM_BARS = 1400;
    enum uint WARMUP = 45;

    // Initial cointegration parameters & time-varying drift schedule
    double x = 80.0 + cast(double)(pair_idx * 17);
    double true_alpha = 2.5 + 0.4 * cast(double)pair_idx;
    double true_beta = 1.15 + 0.12 * cast(double)(pair_idx % 5);
    double spread = 0.0;

    // OU mean-reversion speed + observation volatility
    double kappa = 0.14 + 0.02 * cast(double)(pair_idx % 3);
    double spread_sigma = 0.55 + 0.08 * cast(double)(pair_idx % 4);
    double delta = 1.5e-4 + 0.5e-4 * cast(double)(pair_idx % 3);

    KalmanPairsFilter kf;
    kalman_init(&kf, 0.0, 1.0, 4.0, delta, 0.65);

    int pos = 0; // -1 short spread, 0 flat, +1 long spread
    double entry_beta = 1.0;
    double prev_y = true_alpha + true_beta * x;
    double prev_x = x;

    double pnl = 0.0;
    double peak_pnl = 0.0;
    double max_dd = 0.0;
    double sum_ret = 0.0;
    double sum_ret2 = 0.0;
    double sq_beta_err = 0.0;
    uint trades = 0;
    uint cooldown = 0;

    ulong h = 14695981039346656037UL;

    for (uint t = 0; t < NUM_BARS; t++) {
        // Synthesize price X (geometric/arithmetic factor walk) and time-varying beta_t
        double nx = rand_normal(&rng);
        double ns = rand_normal(&rng);
        double nb = rand_normal(&rng);

        x += 0.02 + 0.85 * nx;
        if (x < 15.0) x = 15.0;

        // Structural regime shift mid-series plus smooth random walk in beta
        true_beta += 0.004 * nb;
        if (t == 650) {
            true_beta += (pair_idx & 1) == 0 ? 0.22 : -0.18;
            true_alpha += 0.8;
        }
        // OU mean-reverting spread residual
        spread = (1.0 - kappa) * spread + spread_sigma * ns;
        double y = true_alpha + true_beta * x + spread;

        // Accrue mark-to-market PnL from previous bar position before updating signal
        if (t > WARMUP && pos != 0) {
            double bar_pnl = cast(double)pos * ((y - prev_y) - entry_beta * (x - prev_x));
            pnl += bar_pnl;
            if (pnl > peak_pnl) peak_pnl = pnl;
            double dd = peak_pnl - pnl;
            if (dd > max_dd) max_dd = dd;
            sum_ret += bar_pnl;
            sum_ret2 += bar_pnl * bar_pnl;
        }

        double z = kalman_update(&kf, x, y);

        if (t >= WARMUP) {
            double berr = kf.beta - true_beta;
            sq_beta_err += berr * berr;

            if (cooldown > 0) {
                cooldown--;
            } else if (pos == 0) {
                if (z < -2.0 && z > -4.2) {
                    pos = 1;
                    entry_beta = kf.beta;
                    pnl -= 0.0002 * (d_fabs(y) + d_fabs(entry_beta * x));
                    trades++;
                } else if (z > 2.0 && z < 4.2) {
                    pos = -1;
                    entry_beta = kf.beta;
                    pnl -= 0.0002 * (d_fabs(y) + d_fabs(entry_beta * x));
                    trades++;
                }
            } else {
                // Exit on mean reversion (|z| < 0.45) or stop-loss (|z| > 4.2)
                if ((pos == 1 && z >= -0.45) || (pos == -1 && z <= 0.45) || d_fabs(z) > 4.2) {
                    pnl -= 0.0002 * (d_fabs(y) + d_fabs(entry_beta * x));
                    if (d_fabs(z) > 4.2) cooldown = 10;
                    pos = 0;
                } else if (d_fabs(kf.beta - entry_beta) > 0.08) {
                    // Dynamic hedge-ratio rebalance
                    double dbeta = d_fabs(kf.beta - entry_beta);
                    pnl -= 0.0002 * dbeta * d_fabs(x);
                    entry_beta = kf.beta;
                }
            }

            if ((t & 31) == 0) {
                h = fnv_mix(h, quant(kf.alpha, 1e5));
                h = fnv_mix(h, quant(kf.beta, 1e6));
                h = fnv_mix(h, quant(z, 1e5));
                h = fnv_mix(h, quant(kf.p11, 1e7));
            }
        }

        prev_x = x;
        prev_y = y;
    }

    double n_eval = cast(double)(NUM_BARS - WARMUP);
    double mean_r = sum_ret / n_eval;
    double var_r = (sum_ret2 / n_eval) - mean_r * mean_r;
    double sharpe = var_r > 1e-12 ? (mean_r / d_sqrt(var_r)) * d_sqrt(252.0) : 0.0;

    PairSummary res;
    res.final_alpha = kf.alpha;
    res.final_beta = kf.beta;
    res.beta_rmse = d_sqrt(sq_beta_err / n_eval);
    res.total_pnl = pnl;
    res.max_drawdown = max_dd;
    res.sharpe_proxy = sharpe;
    res.trades = trades;
    res.state_hash = h;
    return res;
}
