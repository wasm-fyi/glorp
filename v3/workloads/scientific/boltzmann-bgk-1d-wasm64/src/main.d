module main;

import math_simd;
import quadrature;
import bgk_solver;

@nogc nothrow:

__gshared BgkState g_state;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

pragma(inline, true)
ulong hashQuant(ulong h, double v, double scale) {
    double s = v * scale;
    if (s > 2e9) s = 2e9;
    if (s < -2e9) s = -2e9;
    int q = cast(int)(s >= 0.0 ? (s + 0.5) : (s - 0.5));
    return fnv1a64(h, cast(ulong)(cast(uint)q));
}

extern(C) ulong benchmark() {
    if (!initGaussHermiteGrid(&g_state.vg, 1.05)) {
        return 0xDEAD0001UL;
    }

    immutable double[3] kn_list = [0.002, 0.05, 0.5];
    enum double dx = 1.0 / cast(double)NX;
    enum double dt = 0.00055; // CFL ~ 0.55 for v_max ~ 7.1

    ulong h = 14695981039346656037UL;

    for (int r = 0; r < 3; r++) {
        double kn = kn_list[r];
        initSodShockTube(&g_state);

        if (!computeMoments(&g_state)) return 0xDEAD0002UL;
        double init_mass = 0.0;
        double init_energy = 0.0;
        for (int i = NGHOST; i < NGHOST + NX; i++) {
            init_mass += g_state.rho[i] * dx;
            init_energy += (1.5 * g_state.rho[i] * g_state.temp[i] + 0.5 * g_state.rho[i] * g_state.u[i] * g_state.u[i]) * dx;
        }

        // Advance up to t = 0.077 (140 steps) before waves reach boundaries
        for (int step = 0; step < 140; step++) {
            if (!stepStrangBgk(&g_state, kn, dt, dx)) {
                return 0xDEAD0003UL;
            }
        }

        if (!computeMoments(&g_state)) return 0xDEAD0004UL;

        double final_mass = 0.0;
        double final_energy = 0.0;
        for (int i = NGHOST; i < NGHOST + NX; i++) {
            final_mass += g_state.rho[i] * dx;
            final_energy += (1.5 * g_state.rho[i] * g_state.temp[i] + 0.5 * g_state.rho[i] * g_state.u[i] * g_state.u[i]) * dx;

            h = hashQuant(h, g_state.rho[i], 100000.0);
            h = hashQuant(h, g_state.u[i], 100000.0);
            h = hashQuant(h, g_state.temp[i], 100000.0);
            h = hashQuant(h, g_state.q_flux[i], 100000.0);
        }

        if (fabs_hw(final_mass - init_mass) > 0.015) return 0xDEAD0005UL;
        if (fabs_hw(final_energy - init_energy) > 0.025) return 0xDEAD0006UL;
    }

    return h;
}
