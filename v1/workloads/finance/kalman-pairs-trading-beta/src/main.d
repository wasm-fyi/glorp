module main;

import backtest;

extern (C) @nogc nothrow:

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
    ulong hash = 14695981039346656037UL;
    enum uint NUM_PAIRS = 8;

    for (uint p = 0; p < NUM_PAIRS; p++) {
        PairSummary s = simulate_kalman_pair(p, 0x4b414c4d414e5f32UL);
        hash = fnv_mix(hash, s.state_hash);
        hash = fnv_mix(hash, quant(s.final_alpha, 1e5));
        hash = fnv_mix(hash, quant(s.final_beta, 1e6));
        hash = fnv_mix(hash, quant(s.beta_rmse, 1e6));
        hash = fnv_mix(hash, quant(s.total_pnl, 1e4));
        hash = fnv_mix(hash, quant(s.max_drawdown, 1e4));
        hash = fnv_mix(hash, quant(s.sharpe_proxy, 1e5));
        hash = fnv_mix(hash, cast(ulong)s.trades);
    }

    return hash;
}
