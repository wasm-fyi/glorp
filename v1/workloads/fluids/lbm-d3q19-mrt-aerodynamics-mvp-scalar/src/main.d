module main;

import d3q19;
import mrt_collision;
import streaming_bc;
import aerodynamics;

extern(C) @nogc nothrow:

__gshared LbmGrid g_grid;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 0x100000001b3UL;
    }
    return h;
}

private ulong hashFloatQuantized(ulong h, float x, float scale) {
    // Quantize to deterministic signed integer to avoid tiny rounding noise while preserving full physics fidelity
    long q = cast(long)(x * scale);
    return fnv1a64(h, cast(ulong)q);
}

// Known-Answer Tests:
// 1. Verify exact Gram-Schmidt orthogonality M * M^T == diag(D)
// 2. Verify equilibrium invariance: MRT collision leaves Maxwell-Boltzmann equilibrium invariant
private ulong runSelfTests() {
    if (verifyMrtOrthogonality() != 0) {
        return 0xDEAD0001UL;
    }

    // Equilibrium invariance check for non-zero 3D velocity
    float[Q] f;
    float rho = 1.025f;
    float ux = 0.06f, uy = -0.025f, uz = 0.015f;
    for (int q = 0; q < Q; q++) {
        f[q] = feqScalar(q, rho, ux, uy, uz);
    }
    MrtParams p = makeHighReMrtParams(0.008f, 0.14f);
    collideCellScalar(f.ptr, &p);

    float maxErr = 0.0f;
    for (int q = 0; q < Q; q++) {
        float eq = feqScalar(q, rho, ux, uy, uz);
        float err = f[q] - eq;
        if (err < 0.0f) err = -err;
        if (err > maxErr) maxErr = err;
    }
    if (maxErr > 1e-3f) {
        return 0xDEAD0002UL;
    }
    return 0;
}

private ulong runWindTunnelScenario(int bodyKind, float uInlet, float nu0, int numSteps, ulong h) {
    initGridUniform(&g_grid, 1.0f, uInlet, 0.0f, 0.0f, nu0);
    int solidCells = buildBluffBody(&g_grid, bodyKind);
    h = fnv1a64(h, cast(ulong)solidCells);

    MrtParams params = makeHighReMrtParams(nu0, 0.14f);
    AeroForces forces;
    float dragAccum = 0.0f;
    float liftAccum = 0.0f;
    float sideAccum = 0.0f;
    int lastLinks = 0;

    for (int step = 0; step < numSteps; step++) {
        collideGridMrtSimd(&g_grid, &params);
        streamAndBounceBack(&g_grid, &forces);
        applyWindTunnelBC(&g_grid, uInlet, step);

        if (step >= numSteps / 2) {
            dragAccum += forces.dragX;
            liftAccum += forces.liftY;
            sideAccum += forces.sideZ;
        }
        lastLinks = forces.boundaryLinks;

        // Sample intermediate aerodynamic force trace
        if ((step & 7) == 7) {
            h = hashFloatQuantized(h, forces.dragX, 10000.0f);
            h = hashFloatQuantized(h, forces.liftY, 10000.0f);
            h = hashFloatQuantized(h, forces.sideZ, 10000.0f);
        }
    }

    // Final collision pass to synchronize macroscopic fields (rho, u, nuEff)
    collideGridMrtSimd(&g_grid, &params);

    WakeDiagnostics diag;
    analyzeWake(&g_grid, &diag);

    // Reference dynamic pressure * frontal area proxy for C_D / C_L normalization
    float halfSamples = cast(float)(numSteps - numSteps / 2);
    float meanDrag = dragAccum / halfSamples;
    float meanLift = liftAccum / halfSamples;
    float meanSide = sideAccum / halfSamples;

    h = fnv1a64(h, cast(ulong)lastLinks);
    h = hashFloatQuantized(h, meanDrag, 100000.0f);
    h = hashFloatQuantized(h, meanLift, 100000.0f);
    h = hashFloatQuantized(h, meanSide, 100000.0f);

    h = hashFloatQuantized(h, diag.meanRho, 1000000.0f);
    h = hashFloatQuantized(h, diag.kineticEnergy, 10000.0f);
    h = hashFloatQuantized(h, diag.enstrophy, 100000.0f);
    h = hashFloatQuantized(h, diag.maxVorticity, 100000.0f);
    h = hashFloatQuantized(h, diag.totalQCriterionPos, 1000000.0f);
    h = hashFloatQuantized(h, diag.meanNuEff, 1000000.0f);
    h = fnv1a64(h, cast(ulong)diag.vortexCoreCells);
    h = hashFloatQuantized(h, diag.wakeDeficitX, 100000.0f);
    h = hashFloatQuantized(h, diag.wakeShearY, 100000.0f);

    // Sample 3D wake velocity probes along centerplane and shear layers
    for (int x = 14; x < NX - 2; x += 4) {
        for (int y = 4; y <= 11; y += 3) {
            int idx = cellIdx(x, y, NZ / 2);
            h = hashFloatQuantized(h, g_grid.ux[idx], 100000.0f);
            h = hashFloatQuantized(h, g_grid.uy[idx], 100000.0f);
            h = hashFloatQuantized(h, g_grid.uz[idx], 100000.0f);
            h = hashFloatQuantized(h, g_grid.rho[idx], 100000.0f);
        }
    }

    return h;
}

export ulong benchmark() {
    ulong err = runSelfTests();
    if (err != 0) return err;

    ulong h = 0xcbf29ce484222325UL;

    // Scenario 1: High-Reynolds 3D bluff cylinder + splitter plate (nu = 0.005, u0 = 0.085)
    h = runWindTunnelScenario(BODY_BLUFF_CYLINDER, 0.085f, 0.005f, 28, h);

    // Scenario 2: 3D slanted-back Ahmed reference automotive bluff body (nu = 0.004, u0 = 0.090)
    h = runWindTunnelScenario(BODY_AHMED_SLANT, 0.090f, 0.004f, 28, h);

    return h;
}
