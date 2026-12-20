module main;

import kelly;

extern (C) @nogc nothrow:

private ulong splitmix64(ulong* s) {
    *s += 0x9e3779b97f4a7c15UL;
    ulong z = *s;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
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

ulong benchmark() {
    ulong rng = 0x4b454c4c595f5631UL;
    ulong hash = 14695981039346656037UL;

    // 1. Mutually-exclusive multi-outcome Kelly sweeps (40 race/event books)
    double[10] probs;
    double[10] odds;
    double[10] fracs;

    for (uint b = 0; b < 40; b++) {
        uint n = 5 + (b % 6);
        double p_sum = 0.0;
        for (uint i = 0; i < n; i++) {
            double u = cast(double)(splitmix64(&rng) >> 11) * 1.1102230246251565e-16;
            probs[i] = 0.05 + u;
            p_sum += probs[i];
        }
        for (uint i = 0; i < n; i++) {
            probs[i] /= p_sum;
            double v = cast(double)(splitmix64(&rng) >> 11) * 1.1102230246251565e-16;
            // Mispriced odds with realistic vig/edge dispersion
            odds[i] = (0.85 + 0.55 * v) / probs[i];
        }
        double lg = solve_mutually_exclusive_kelly(n, probs.ptr, odds.ptr, fracs.ptr);
        hash = fnv_mix(hash, quant(lg, 1e8));
        for (uint i = 0; i < n; i++) {
            hash = fnv_mix(hash, quant(fracs[i], 1e8));
        }
    }

    // 2. Correlated multi-asset continuous Kelly + fractional-Kelly drawdown cap (24 portfolios)
    enum uint NA = 6;
    enum uint NS = 64;
    double[NS] pi;
    double[NS * NA] ret_mat;

    for (uint p = 0; p < 24; p++) {
        double pi_sum = 0.0;
        for (uint s = 0; s < NS; s++) {
            // Two shared market/volatility factors + idiosyncratic component per scenario
            double u1 = cast(double)(splitmix64(&rng) >> 11) * 1.1102230246251565e-16 - 0.5;
            double u2 = cast(double)(splitmix64(&rng) >> 11) * 1.1102230246251565e-16 - 0.5;
            pi[s] = 1.0 + 0.3 * u1;
            pi_sum += pi[s];

            for (uint j = 0; j < NA; j++) {
                double eps = cast(double)(splitmix64(&rng) >> 11) * 1.1102230246251565e-16 - 0.5;
                double drift = 0.012 + 0.004 * cast(double)((j + p) % 4);
                double beta1 = 0.14 * (1.0 - 0.15 * cast(double)(j & 1));
                double beta2 = (j < 3 ? 0.10 : -0.08);
                ret_mat[s * NA + j] = drift + beta1 * u1 + beta2 * u2 + 0.18 * eps;
            }
        }
        for (uint s = 0; s < NS; s++) pi[s] /= pi_sum;

        double dd_cap = 0.18 + 0.03 * cast(double)(p % 4);
        double dd_prob = 0.04 + 0.02 * cast(double)(p % 3);
        PortfolioKellyResult r = solve_correlated_kelly(
            NA, NS, pi.ptr, ret_mat.ptr, 2.2, dd_cap, dd_prob
        );

        hash = fnv_mix(hash, quant(r.full_log_growth, 1e8));
        hash = fnv_mix(hash, quant(r.capped_log_growth, 1e8));
        hash = fnv_mix(hash, quant(r.chosen_lambda, 1e4));
        hash = fnv_mix(hash, quant(r.tail_loss_95, 1e6));
        hash = fnv_mix(hash, cast(ulong)r.newton_iters);
        for (uint j = 0; j < NA; j++) {
            hash = fnv_mix(hash, quant(r.capped_fracs[j], 1e7));
        }
    }

    return hash;
}
