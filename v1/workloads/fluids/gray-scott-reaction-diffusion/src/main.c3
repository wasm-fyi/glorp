module main;

import grid;
import gray_scott;

GrayScottGrid g_grid;

struct RegimeParam {
    double feed;
    double kill;
    int steps;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;

    RegimeParam[4] regimes = {
        { 0.0367, 0.0649, 260 }, /* Mitosis */
        { 0.0545, 0.0620, 260 }, /* Coral branches */
        { 0.0300, 0.0600, 260 }, /* Solitons */
        { 0.0390, 0.0580, 260 }, /* Fingerprint stripes */
    };

    const double DU = 0.16;
    const double DV = 0.08;
    const double DT = 1.0;

    for (int r = 0; r < 4; r++) {
        grid::init_morphogenesis_seeds(&g_grid, r);

        double* u_cur = &g_grid.u0[0];
        double* v_cur = &g_grid.v0[0];
        double* u_nxt = &g_grid.u1[0];
        double* v_nxt = &g_grid.v1[0];

        int n_steps = regimes[r].steps;
        double feed = regimes[r].feed;
        double kill = regimes[r].kill;

        for (int s = 0; s < n_steps; s++) {
            gray_scott::step_gray_scott(u_cur, v_cur, u_nxt, v_nxt, DU, DV, feed, kill, DT);
            double* ut = u_cur; u_cur = u_nxt; u_nxt = ut;
            double* vt = v_cur; v_cur = v_nxt; v_nxt = vt;

            if ((s % 130) == 129) {
                PatternMetrics pm = gray_scott::compute_pattern_metrics(u_cur, v_cur);
                h = gray_scott::hash_f64(h, pm.mean_u, 1e6);
                h = gray_scott::hash_f64(h, pm.mean_v, 1e6);
                h = gray_scott::hash_f64(h, pm.grad_energy, 1e4);
            }
        }

        PatternMetrics fin = gray_scott::compute_pattern_metrics(u_cur, v_cur);
        if (fin.min_val < -1e-12 || fin.max_val > 1.0 + 1e-12) {
            return 0xDEAD0000 | (ulong)r;
        }
        if (fin.grad_energy <= 1e-4 || fin.active_cells == 0) {
            return 0xDEAD0100 | (ulong)r;
        }

        h = gray_scott::fnv1a64_u64(h, fin.field_hash);
        h = gray_scott::fnv1a64_u64(h, fin.active_cells);
        h = gray_scott::hash_f64(h, fin.mean_u, 1e6);
        h = gray_scott::hash_f64(h, fin.mean_v, 1e6);
        h = gray_scott::hash_f64(h, fin.grad_energy, 1e4);
    }

    return h;
}
