module main;

import math_pure;
import history;
import dde;

history::HistoryRing g_ring;

fn ulong fnv1a64(ulong h, ulong v) @inline {
    ulong x = h;
    ulong w = v;
    for (int i = 0; i < 8; i++) {
        x = (x ^ (w & 0xFF)) * 1099511628211;
        w >>= 8;
    }
    return x;
}

fn ulong quant_f64(double v, double scale) @inline {
    return (ulong)math_pure::round_i64(v * scale);
}

fn ulong benchmark() @export("benchmark") {
    dde::DdeConfig[3] configs = {
        { dde::MODEL_MACKEY_GLASS, 1, 0.0, 50.0, 2.0, 0.0,  1e-5, 1e-7, 0.05, 0.25 },
        { dde::MODEL_HUTCHINSON,   1, 0.0, 40.0, 1.5, 0.0,  1e-5, 1e-7, 0.05, 0.20 },
        { dde::MODEL_GOODWIN,      3, 0.0, 45.0, 1.4, 0.85, 1e-5, 1e-7, 0.05, 0.20 },
    };

    ulong h = 14695981039346656037;
    for (int i = 0; i < 3; i++) {
        dde::DdeStats st = dde::solve_dde(&g_ring, &configs[i]);
        if (st.steps_accepted < 50 || st.breaks_hit == 0) {
            return 0xDEAD0000 | (ulong)i;
        }
        h = fnv1a64(h, (ulong)st.steps_accepted);
        h = fnv1a64(h, (ulong)st.steps_rejected);
        h = fnv1a64(h, (ulong)st.breaks_hit);
        h = fnv1a64(h, quant_f64(st.checksum_acc, 1e8));
        for (int d = 0; d < configs[i].dim; d++) {
            h = fnv1a64(h, quant_f64(st.y_final[d], 1e9));
        }

        // Also sample interpolated historical trajectory across final window
        double t_end = configs[i].t_end;
        for (int s = 1; s <= 16; s++) {
            double ts = t_end - (double)s * 0.5;
            math_pure::Double4 ys = history::ring_eval(&g_ring, ts);
            h = fnv1a64(h, quant_f64(ys[0], 1e8));
        }
    }
    return h;
}
