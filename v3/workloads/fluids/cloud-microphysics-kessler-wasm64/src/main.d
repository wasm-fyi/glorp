module main;

import math_d;
import atmos;
import kessler;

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

private AtmosColumn g_col;

export ulong benchmark() {
    ulong h = 14695981039346656037UL;

    struct Scenario {
        double t_sfc;
        double rh_sfc;
        double w_max;
        int kind;
        int steps;
    }

    Scenario[4] scenarios = [
        Scenario(296.0, 0.85, 2.2, 0, 160),
        Scenario(301.5, 0.92, 5.5, 1, 180),
        Scenario(299.0, 0.88, 7.5, 2, 180),
        Scenario(294.0, 0.50, 0.8, 3, 140),
    ];

    for (int i = 0; i < 4; i++) {
        init_hydrostatic_column(&g_col, scenarios[i].t_sfc, scenarios[i].rh_sfc,
                                scenarios[i].w_max, scenarios[i].kind);
        KesslerDiagnostics d = run_kessler_column(&g_col, scenarios[i].steps, 4.0);

        if (d.mass_rel_err > 1e-6) {
            return 0xDEAD0000UL | cast(ulong)i;
        }
        for (int k = 0; k < NZ; k++) {
            if (g_col.qv[k] < 0.0 || g_col.qc[k] < 0.0 || g_col.qr[k] < 0.0) {
                return 0xDEAD0100UL | cast(ulong)i;
            }
        }

        h = hash_f64(h, d.precip_mm, 1e4);
        h = hash_f64(h, d.peak_qc, 1e7);
        h = hash_f64(h, d.peak_qr, 1e7);
        h = hash_f64(h, d.max_vt, 1e4);
        for (int k = 0; k < NZ; k += 4) {
            h = hash_f64(h, g_col.theta[k], 1e3);
            h = hash_f64(h, g_col.qv[k], 1e7);
            h = hash_f64(h, g_col.qc[k], 1e7);
            h = hash_f64(h, g_col.qr[k], 1e7);
        }
    }

    return h;
}
