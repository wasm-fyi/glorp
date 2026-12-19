module main;

import toeplitz;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn double rand_f64(ulong* state) {
    ulong bits = splitmix64(state) >> 11;
    return (double)bits * (1.0 / 9007199254740992.0) - 0.5;
}

fn long round_i64(double v) {
    return v >= 0.0 ? (long)(v + 0.5) : (long)(v - 0.5);
}

toeplitz::LevinsonWorkspace g_ws;

fn void build_spd_autocorr(toeplitz::LevinsonWorkspace* ws, usz n, double diag_boost, ulong* rng) {
    // Generate FIR impulse response h[0..n-1] and compute exact unbiased-style sample autocorrelation
    // r[k] = sum_{j=0}^{n-1-k} h[j]*h[j+k] + diag_boost * delta[k,0]
    for (usz i = 0; i < n; i++) {
        double decay = 1.0 / (1.0 + 0.08 * (double)i);
        ws.fir[i] = decay * (0.7 + rand_f64(rng));
    }
    for (usz k = 0; k <= n; k++) {
        double acc = 0.0;
        for (usz j = 0; j + k < n; j++) {
            acc += ws.fir[j] * ws.fir[j + k];
        }
        if (k == 0) acc += diag_boost;
        ws.r[k] = acc;
    }
}

fn ulong verify_golden() {
    // Exact AR(2) Yule-Walker: r = [1.0, 0.5, 0.25, 0.125, ...] (exponential Markov-1, a1=-0.5, a2=0, E=0.75)
    double rho = 0.5;
    double pwr = 1.0;
    for (usz k = 0; k <= 8; k++) {
        g_ws.r[k] = pwr;
        pwr *= rho;
    }
    double err_yw = 0.0;
    if (!toeplitz::levinson_durbin_yw(&g_ws, 8, &err_yw)) {
        $$trap();
    }
    if (toeplitz::abs_d(g_ws.a[1] + 0.5) > 1e-12 || toeplitz::abs_d(err_yw - 0.75) > 1e-12) {
        $$trap();
    }
    if (toeplitz::yw_relative_residual(&g_ws, 8) > 1e-12) {
        $$trap();
    }

    for (usz i = 0; i < 8; i++) {
        g_ws.b[i] = (double)(i + 1) * 0.5 - 1.25;
    }
    if (!toeplitz::levinson_solve(&g_ws, 8)) {
        $$trap();
    }
    if (toeplitz::toeplitz_relative_residual(&g_ws, 8) > 1e-12) {
        $$trap();
    }

    ulong h = 14695981039346656037;
    for (usz i = 0; i < 8; i++) {
        h = fnv1a64_u64(h, (ulong)round_i64(g_ws.x[i] * 65536.0));
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = verify_golden();
    ulong rng = 0x5555555555555555;

    usz[4] orders = { 32, 64, 128, 256 };
    double[4] boosts = { 0.4, 0.6, 0.8, 1.0 };

    for (usz c = 0; c < 4; c++) {
        usz n = orders[c];
        for (usz trial = 0; trial < 3; trial++) {
            build_spd_autocorr(&g_ws, n, boosts[c] + 0.1 * (double)trial, &rng);

            double err_yw = 0.0;
            if (!toeplitz::levinson_durbin_yw(&g_ws, n, &err_yw)) {
                $$trap();
            }
            if (toeplitz::yw_relative_residual(&g_ws, n) > 1e-9) {
                $$trap();
            }
            h = fnv1a64_u64(h, (ulong)round_i64(err_yw * 65536.0));
            for (usz m = 1; m <= n; m += 5) {
                h = fnv1a64_u64(h, (ulong)round_i64(g_ws.refl[m] * 65536.0));
            }

            for (usz i = 0; i < n; i++) {
                g_ws.b[i] = rand_f64(&rng) * 8.0;
            }
            if (!toeplitz::levinson_solve(&g_ws, n)) {
                $$trap();
            }
            if (toeplitz::toeplitz_relative_residual(&g_ws, n) > 1e-9) {
                $$trap();
            }
            for (usz i = 0; i < n; i += 4) {
                h = fnv1a64_u64(h, (ulong)round_i64(g_ws.x[i] * 8192.0));
            }
        }
    }

    return h;
}
