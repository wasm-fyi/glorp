module main;

import csr_matrix;
import precond;
import fgmres;

extern(C) @nogc nothrow:

__gshared CsrMatrix gMat = void;
__gshared FgmresWorkspace gWs = void;
__gshared double[MAX_N] gB = void;
__gshared double[MAX_N] gX = void;
__gshared double[MAX_N] gXTrue = void;

private ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFUL;
        h *= 1099511628211UL;
    }
    return h;
}

private ulong doubleBits(double d) {
    union U { double f; ulong u; }
    U u;
    u.f = d;
    return u.u;
}

private double maxAbsDiff(const(double)* a, const(double)* b, uint n) {
    double m = 0.0;
    for (uint i = 0; i < n; i++) {
        double d = fabs64(a[i] - b[i]);
        if (d > m) m = d;
    }
    return m;
}

private ulong runCase(
    uint mode,
    uint restartDim,
    uint maxIters,
    double tol,
    ulong* hashInOut,
    uint tag
) {
    FgmresStats stats;
    zeroVec(gX.ptr, gMat.n);

    solveFgmres(&gWs, &gMat, gB.ptr, gX.ptr, restartDim, maxIters, tol, mode, &stats);

    if (!stats.converged) {
        return 0xDEAD0000UL | tag;
    }
    if (stats.relRes > tol * 10.0) {
        return 0xDEAD1000UL | tag;
    }
    if (stats.maxOrthoDefect > 1e-9) {
        return 0xDEAD2000UL | tag;
    }

    double errInf = maxAbsDiff(gX.ptr, gXTrue.ptr, gMat.n);
    if (errInf > 1e-5) {
        return 0xDEAD3000UL | tag;
    }

    ulong h = *hashInOut;
    h = fnv1a64(h, cast(ulong)gMat.n);
    h = fnv1a64(h, cast(ulong)gMat.nnz);
    h = fnv1a64(h, cast(ulong)stats.restarts);
    h = fnv1a64(h, cast(ulong)stats.totalIters);
    h = fnv1a64(h, cast(ulong)stats.innerSweeps);
    h = fnv1a64(h, cast(ulong)stats.innerKrylovSteps);

    // Hash quantized solution values (1e-8 precision) for strict cross-runtime stability
    for (uint i = 0; i < gMat.n; i++) {
        long q = cast(long)(gX[i] * 1.0e8 + (gX[i] >= 0.0 ? 0.5 : -0.5));
        h = fnv1a64(h, cast(ulong)q);
    }
    *hashInOut = h;
    return 0;
}

ulong benchmark() {
    ulong h = 14695981039346656037UL;

    // 1. Known-answer verification on small 4x4 nonsymmetric convection-diffusion grid (N=16)
    buildConvectionDiffusion2D(&gMat, 4, 4, 1.0, 0.8, 1.5, -0.9, 0.25, gB.ptr, gXTrue.ptr);
    ulong err = runCase(1, 10, 60, 1e-11, &h, 1);
    if (err != 0) return err;

    // 2. Heavy Case A: 24x24 anisotropic convection-diffusion (N=576) with Variable-Omega SSOR
    buildConvectionDiffusion2D(&gMat, 24, 24, 1.25, 0.45, 2.4, 1.1, 0.08, gB.ptr, gXTrue.ptr);
    err = runCase(0, 16, 160, 1e-9, &h, 2);
    if (err != 0) return err;

    // 3. Heavy Case B: 25x24 skewed high-Peclet convection-diffusion (N=600) with Inner-FGMRES preconditioner
    buildConvectionDiffusion2D(&gMat, 25, 24, 0.75, 1.15, 3.2, -2.1, 0.05, gB.ptr, gXTrue.ptr);
    err = runCase(1, 14, 120, 1e-9, &h, 3);
    if (err != 0) return err;

    // 4. Heavy Case C: 16x16 coupled 2-field advection-reaction (N=512) with Inner-FGMRES preconditioner
    buildCoupledAdvectionReaction(&gMat, 16, 16, 0.65, gB.ptr, gXTrue.ptr);
    err = runCase(1, 16, 140, 1e-9, &h, 4);
    if (err != 0) return err;

    return h;
}
