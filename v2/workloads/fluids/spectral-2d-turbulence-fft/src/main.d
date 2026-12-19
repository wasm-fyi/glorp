module main;

import spectral_ops;
import rk4_solver;
import diagnostics;

extern (C) @nogc nothrow:

__gshared SpectralContext g_ctx = void;
__gshared Rk4Workspace g_ws = void;
__gshared TurbulenceDiagnostics g_diag0 = void;
__gshared TurbulenceDiagnostics g_diag1 = void;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong verifyKat() {
    // 1. 2D KissFFT forward + inverse roundtrip verification
    enum double TAU = 6.28318530718;
    for (uint y = 0; y < N; y++) {
        double py = (cast(double) y / cast(double) N) * TAU;
        for (uint x = 0; x < N; x++) {
            double px = (cast(double) x / cast(double) N) * TAU;
            float val = cast(float) (2.0 * cos(3.0 * px) * sin(2.0 * py) + 0.5 * sin(px - 4.0 * py));
            g_ws.w_phys[y * N + x] = val;
            g_ctx.cpx_tmp[y * N + x] = KissCpx(val, 0.0f);
        }
    }
    fft2dForward(&g_ctx, g_ctx.cpx_tmp.ptr, g_ws.w_hat.ptr);
    fft2dInverse(&g_ctx, g_ws.w_hat.ptr, g_ctx.cpx_tmp.ptr);
    float max_err = 0.0f;
    for (uint i = 0; i < N2; i++) {
        float d = g_ctx.cpx_tmp[i].r - g_ws.w_phys[i];
        if (d < 0.0f) d = -d;
        if (d > max_err) max_err = d;
    }
    if (max_err > 1e-4f) return 0xDEAD0001UL;

    // 2. Taylor-Green exact steady eigenmode: J(psi, omega) = 0 -> pure hyperviscous decay!
    for (uint y = 0; y < N; y++) {
        double py = (cast(double) y / cast(double) N) * TAU;
        for (uint x = 0; x < N; x++) {
            double px = (cast(double) x / cast(double) N) * TAU;
            g_ctx.cpx_tmp[y * N + x] = KissCpx(cast(float) (4.0 * cos(2.0 * px) * cos(2.0 * py)), 0.0f);
        }
    }
    fft2dForward(&g_ctx, g_ctx.cpx_tmp.ptr, g_ws.w_hat.ptr);
    applyDealiasMask(&g_ctx, g_ws.w_hat.ptr);
    computeTurbulenceDiagnostics(&g_ctx, g_ws.w_hat.ptr, &g_diag0);

    float nu4 = 1e-4f;
    float dt = 0.02f;
    for (uint s = 0; s < 5; s++) {
        rk4Step(&g_ctx, &g_ws, dt, nu4, 0.0f);
    }
    computeTurbulenceDiagnostics(&g_ctx, g_ws.w_hat.ptr, &g_diag1);

    // k^2 = 2^2 + 2^2 = 8 -> enstrophy decays by exp(-2 * nu4 * k^4 * t) = exp(-2 * 1e-4 * 64 * 0.1)
    double expected_z = cast(double) g_diag0.enstrophy * exp(-2.0 * cast(double) nu4 * 64.0 * 0.1);
    double rel = (cast(double) g_diag1.enstrophy - expected_z) / expected_z;
    if (rel < -5e-3 || rel > 5e-3) return 0xDEAD0002UL;

    return 0UL;
}

private ulong runTurbulenceCase(bool mcwilliams, uint steps, float dt, float nu4, float ekman) {
    if (mcwilliams) {
        initMcWilliamsTurbulence(&g_ctx, &g_ws, 6.0f, 3.8f, 0x9E3779B97F4A7C15UL);
    } else {
        initDoubleShearLayer(&g_ctx, &g_ws);
    }

    computeTurbulenceDiagnostics(&g_ctx, g_ws.w_hat.ptr, &g_diag0);

    ulong h = 14695981039346656037UL;
    for (uint s = 0; s < steps; s++) {
        rk4Step(&g_ctx, &g_ws, dt, nu4, ekman);
    }
    computeTurbulenceDiagnostics(&g_ctx, g_ws.w_hat.ptr, &g_diag1);

    // Verify physical invariants: enstrophy dissipates via forward enstrophy cascade, energy stays positive
    if (g_diag1.energy <= 0.0f || g_diag1.enstrophy >= g_diag0.enstrophy) {
        return 0xDEAD0010UL;
    }
    // For McWilliams broadband turbulence, inverse energy cascade shifts centroid wavenumber downward!
    if (mcwilliams && g_diag1.centroid_k >= g_diag0.centroid_k) {
        return 0xDEAD0011UL;
    }

    // Transform final vorticity back to physical space and hash field + isotropic energy spectrum
    fft2dInverse(&g_ctx, g_ws.w_hat.ptr, g_ctx.cpx_tmp.ptr);
    memcpy(g_ws.w_phys.ptr, g_ws.w_phys.ptr, N2 * float.sizeof); // harmless keep/use
    for (uint i = 0; i < N2; i++) {
        int q = cast(int) (g_ctx.cpx_tmp[i].r * 4096.0f);
        h = fnv1a64(h, cast(ulong) cast(uint) q);
    }
    for (uint b = 0; b < NBINS; b++) {
        uint qe = cast(uint) cast(int) (g_diag1.spectrum_e[b] * 65536.0f);
        h = fnv1a64(h, cast(ulong) qe);
    }
    h = fnv1a64(h, cast(ulong) cast(uint) cast(int) (g_diag1.centroid_k * 10000.0f));
    return h;
}

ulong benchmark() {
    glorp_heap_reset();
    memset(&g_ctx, 0, SpectralContext.sizeof);
    memset(&g_ws, 0, Rk4Workspace.sizeof);
    initSpectralContext(&g_ctx);

    ulong err = verifyKat();
    if (err != 0) return err;

    // Case 1: McWilliams 2D decaying turbulence demonstrating inverse energy cascade (k_eff decreases)
    ulong h1 = runTurbulenceCase(true, 18, 0.015f, 3e-6f, 0.01f);
    if ((h1 >> 16) == 0xDEADUL) return h1;

    // Case 2: Double-shear layer Kelvin-Helmholtz vortex roll-up
    ulong h2 = runTurbulenceCase(false, 16, 0.012f, 4e-6f, 0.0f);
    if ((h2 >> 16) == 0xDEADUL) return h2;

    return fnv1a64(h1, h2);
}
