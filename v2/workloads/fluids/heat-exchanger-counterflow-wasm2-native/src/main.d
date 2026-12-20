module main;

import math_d;
import exchanger;
import analytics;

extern(C) @nogc nothrow:

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong hash_f64(ulong h, double x, double scale) {
    double v = x * scale;
    long q = cast(long)(v >= 0.0 ? v + 0.5 : v - 0.5);
    return fnv1a64_u64(h, cast(ulong)q);
}

private ExchangerState g_state;

export ulong benchmark() {
    ulong h = 14695981039346656037UL;

    ExchangerConfig[4] configs = [
        /* 0: Balanced C_r = 1.0, low axial wall conduction (verifies NTU = N/(1+N)) */
        ExchangerConfig(4.0, 1.0, 1.0, 2000.0, 2000.0, 8000.0, 8000.0, 4.0, 4.0, 6000.0, 0.002, 370.0, 290.0, 300.0),
        /* 1: Unbalanced C_r = 0.6, high NTU */
        ExchangerConfig(4.0, 1.2, 0.8, 1800.0, 3000.0, 9000.0, 9000.0, 3.33, 5.0, 5000.0, 0.002, 390.0, 285.0, 295.0),
        /* 2: High axial wall conduction (effectiveness degradation) */
        ExchangerConfig(4.0, 1.0, 1.0, 2000.0, 2000.0, 8000.0, 8000.0, 4.0, 4.0, 6000.0, 0.120, 370.0, 290.0, 300.0),
        /* 3: Asymmetric fast hot / slow cold startup + step load */
        ExchangerConfig(4.0, 1.5, 0.75, 2400.0, 1600.0, 7200.0, 6400.0, 2.67, 5.33, 7500.0, 0.015, 360.0, 280.0, 280.0),
    ];

    for (int sc = 0; sc < 4; sc++) {
        ExchangerConfig cfg = configs[sc];
        init_exchanger(&g_state, &cfg);

        double dt = 0.012; /* CFL <= 0.43 for dx = 4/96 = 0.04167 */
        int total_steps = 3600;
        for (int step = 0; step < total_steps; step++) {
            if (sc == 3 && step == 1600) {
                /* Inlet temperature step-up transient */
                cfg.t_hot_in = 405.0;
            }
            step_exchanger(&g_state, &cfg, dt);

            if ((step % 300) == 299) {
                ThermalMetrics tm = evaluate_metrics(&g_state, &cfg);
                h = hash_f64(h, tm.eff_numerical, 1e6);
                h = hash_f64(h, tm.th_out, 1e4);
                h = hash_f64(h, tm.tc_out, 1e4);
            }
        }

        ThermalMetrics final_m = evaluate_metrics(&g_state, &cfg);
        if (final_m.energy_rel_err > 5e-3) {
            return 0xDEAD0000UL | cast(ulong)sc;
        }
        /* For low-conduction steady cases, check numerical vs analytical NTU effectiveness */
        if (sc <= 1 && abs_d(final_m.eff_numerical - final_m.eff_ntu_ideal) > 2e-2) {
            return 0xDEAD0100UL | cast(ulong)sc;
        }

        h = hash_f64(h, final_m.eff_numerical, 1e6);
        h = hash_f64(h, final_m.lmtd, 1e4);
        h = hash_f64(h, final_m.q_hot, 1e2);
        for (int i = 0; i < N_NODES; i += 6) {
            h = hash_f64(h, g_state.th[i], 1e4);
            h = hash_f64(h, g_state.tc[i], 1e4);
            h = hash_f64(h, g_state.tw[i], 1e4);
        }
    }

    return h;
}
