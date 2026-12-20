module main;

import types;
import fft;
import kdv;

extern (C) @nogc nothrow {
    void* memset(void* dst, int c, size_t n);
    double rt_fabs(double x);
}

private __gshared KdvWorkspace g_ws;

private ulong fnv64(ulong h, ulong v) @nogc nothrow {
    return (h ^ v) * 1099511628211UL;
}

private ulong quantF64(double x, double scale) @nogc nothrow {
    double v = x * scale;
    long q = cast(long)(v >= 0.0 ? v + 0.5 : v - 0.5);
    return cast(ulong)q;
}

private ulong runScenario(ulong h_in, double dt, int steps) @nogc nothrow {
    initSpectralOperators(g_ws, dt);
    fftForward(g_ws, g_ws.u_phys.ptr, g_ws.u_hat.ptr);

    // Enforce initial 2/3 dealiasing
    for (size_t k = 0; k < N_GRID; k++) {
        if (g_ws.dealias_mask[k] == 0) {
            g_ws.u_hat[k] = C64(0.0, 0.0);
        }
    }

    KdvInvariants inv0 = computeInvariants(g_ws);
    for (int s = 0; s < steps; s++) {
        stepIFRK4(g_ws, dt);
    }
    KdvInvariants inv1 = computeInvariants(g_ws);

    // Verify KdV conservation laws (mass I1, momentum I2, Hamiltonian I3)
    if (rt_fabs(inv1.mass_i1 - inv0.mass_i1) > 1e-4) return 0xDEAD0001UL;
    if (rt_fabs(inv1.momentum_i2 - inv0.momentum_i2) > 1e-4) return 0xDEAD0002UL;
    if (rt_fabs(inv1.hamiltonian_i3 - inv0.hamiltonian_i3) > 1e-3) return 0xDEAD0003UL;

    ulong h = fnv64(h_in, quantF64(inv1.mass_i1, 1e6));
    h = fnv64(h, quantF64(inv1.momentum_i2, 1e6));
    h = fnv64(h, quantF64(inv1.hamiltonian_i3, 1e6));
    h = fnv64(h, quantF64(inv1.peak_u, 1e6));

    // Sample physical wave field across domain
    for (size_t i = 0; i < N_GRID; i += 4) {
        h = fnv64(h, quantF64(g_ws.u_phys[i].re, 1e5));
    }
    return h;
}

extern (C) export ulong benchmark() @nogc nothrow {
    memset(&g_ws, 0, KdvWorkspace.sizeof);
    initFFT(g_ws);

    ulong h = 14695981039346656037UL;

    // 1. Single KdV soliton propagation (c = 1.8)
    seedSoliton(g_ws, 1.8, 18.0, false);
    h = runScenario(h, 0.01, 400);
    if (h == 0xDEAD0001UL || h == 0xDEAD0002UL || h == 0xDEAD0003UL) return h;

    // 2. Two-soliton overtaking elastic collision (c1 = 2.4 overtaking c2 = 0.85)
    seedSoliton(g_ws, 2.4, 14.0, false);
    seedSoliton(g_ws, 0.85, 24.0, true);
    h = runScenario(h, 0.008, 1000);
    if (h == 0xDEAD0001UL || h == 0xDEAD0002UL || h == 0xDEAD0003UL) return h;

    // 3. Three-soliton multi-collision wave train
    seedSoliton(g_ws, 2.2, 12.0, false);
    seedSoliton(g_ws, 1.3, 22.0, true);
    seedSoliton(g_ws, 0.6, 32.0, true);
    h = runScenario(h, 0.008, 800);

    return h;
}
