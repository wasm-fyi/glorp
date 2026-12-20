module main;

import grid;
import cip;

extern(C) @nogc nothrow:

__gshared CIPGrid g_grid;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private uint quantizeF(float v) {
    if (v == 0.0f) v = 0.0f;
    float c = clampF(v, -1024.0f, 1024.0f);
    return cast(uint)(cast(int)(c * 4096.0f));
}

ulong benchmark() {
    ulong h = 14695981039346656037UL;

    // Phase 1: Solid-body rotation of Zalesak disk + sharp Gaussian peaks (36 steps)
    initScalarProfile(&g_grid);
    setVelocityField(&g_grid, 1.0f, false);
    GridDiagnostics d0 = computeDiagnosticsSIMD(&g_grid);

    enum float DT_ROT = 0.0045f;
    for (uint step = 0; step < 36; step++) {
        stepCIP2D(&g_grid, DT_ROT);
        if ((step & 7) == 7) {
            GridDiagnostics d = computeDiagnosticsSIMD(&g_grid);
            h = fnv1a64(h, quantizeF(d.mass));
            h = fnv1a64(h, quantizeF(d.peak));
            h = fnv1a64(h, quantizeF(d.energy));
            h = fnv1a64(h, quantizeF(d.gradEnergy));
        }
    }

    GridDiagnostics dRotEnd = computeDiagnosticsSIMD(&g_grid);
    // Verify sub-cell peak preservation (CIP must preserve peak > 0.70 * initial peak!)
    if (dRotEnd.peak < 0.70f * d0.peak) {
        return 0xDEAD1001UL;
    }

    // Phase 2: Rider-Kothe time-periodic vortex stretching & reversal (48 steps)
    initScalarProfile(&g_grid);
    enum uint VORTEX_STEPS = 48;
    enum float DT_VORTEX = 0.0075f;
    enum float TOTAL_T = cast(float)VORTEX_STEPS * DT_VORTEX;

    for (uint step = 0; step < VORTEX_STEPS; step++) {
        float t = (cast(float)step + 0.5f) * DT_VORTEX;
        float tCos = cosApprox(PI_F * t / TOTAL_T);
        setVelocityField(&g_grid, tCos, true);
        stepCIP2D(&g_grid, DT_VORTEX);

        if ((step & 7) == 7) {
            GridDiagnostics d = computeDiagnosticsSIMD(&g_grid);
            h = fnv1a64(h, quantizeF(d.mass));
            h = fnv1a64(h, quantizeF(d.peak));
            h = fnv1a64(h, quantizeF(d.gradEnergy));
        }
    }

    GridDiagnostics dVortexEnd = computeDiagnosticsSIMD(&g_grid);
    if (dVortexEnd.peak < 0.55f * d0.peak) {
        return 0xDEAD2001UL;
    }

    // Hash final scalar & spatial-gradient grids
    for (uint i = 0; i < CELLS; i += 2) {
        ulong p0 = cast(ulong)quantizeF(g_grid.f[i]) | (cast(ulong)quantizeF(g_grid.gx[i]) << 32);
        ulong p1 = cast(ulong)quantizeF(g_grid.gy[i]) | (cast(ulong)quantizeF(g_grid.f[i + 1]) << 32);
        h = fnv1a64(h, p0);
        h = fnv1a64(h, p1);
    }

    return h;
}
