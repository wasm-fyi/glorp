module main;

import math_det;
import sparse_rect;
import cgnr;

@nogc nothrow:

private __gshared NormalEqWorkspace g_ws;

private ulong foldSolution(ulong h, const ref SolverStats st, const(double)* x, uint n) @trusted {
    h = fnvMixU64(h, cast(ulong)st.iters);
    h = fnvMixF64(h, st.residual_norm);
    for (uint j = 0; j < n; j += 4) {
        h = fnvMixF64(h, x[j]);
    }
    return h;
}

extern(C) ulong benchmark() @trusted {
    ulong digest = 0xcbf29ce484222325UL;

    // Problem 1: Overdetermined inconsistent system (M = 640, N = 240)
    // Add structured inconsistent noise to b = A * x_true + noise
    buildOverdeterminedSystem(g_ws.mat, 640, 240, 0x1122334455667788UL);
    ulong rng = 0xabcdef0123456789UL;
    for (uint j = 0; j < 240; j++) {
        g_ws.x_true[j] = 0.5 + 1.2 * (cast(double)(splitmix64(rng) % 1000) / 1000.0);
    }
    matvecA(g_ws.mat, &g_ws.x_true[0], &g_ws.b[0]);
    for (uint i = 0; i < 640; i++) {
        // Inconsistent perturbation so min ||A x - b||_2 > 0
        g_ws.b[i] += 0.25 * (cast(double)(splitmix64(rng) % 2001) - 1000.0) / 1000.0;
    }

    // Unpreconditioned CGNR
    SolverStats s1 = solveCGNR(g_ws, false, 1500, 1e-11);
    if (!s1.converged || s1.normal_rel_res > 1e-9 || s1.residual_norm < 0.1) {
        return 0xDEAD000100000000UL | cast(ulong)s1.iters;
    }
    digest = foldSolution(digest, s1, &g_ws.x[0], 240);

    // Preconditioned CGNR on the exact same system must reach the same least-squares minimum
    double res1 = s1.residual_norm;
    SolverStats s1p = solveCGNR(g_ws, true, 1500, 1e-11);
    if (!s1p.converged || s1p.normal_rel_res > 1e-9 || detFabs(s1p.residual_norm - res1) > 1e-7) {
        return 0xDEAD000200000000UL | cast(ulong)s1p.iters;
    }
    digest = foldSolution(digest, s1p, &g_ws.x[0], 240);

    // Problem 2: Larger overdetermined inconsistent system (M = 800, N = 320)
    buildOverdeterminedSystem(g_ws.mat, 800, 320, 0x9988776655443322UL);
    for (uint j = 0; j < 320; j++) {
        g_ws.x_true[j] = -0.8 + 1.6 * (cast(double)(splitmix64(rng) % 1000) / 1000.0);
    }
    matvecA(g_ws.mat, &g_ws.x_true[0], &g_ws.b[0]);
    for (uint i = 0; i < 800; i++) {
        g_ws.b[i] += 0.18 * (cast(double)(splitmix64(rng) % 2001) - 1000.0) / 1000.0;
    }
    SolverStats s2 = solveCGNR(g_ws, true, 1500, 1e-11);
    if (!s2.converged || s2.normal_rel_res > 1e-9) {
        return 0xDEAD000300000000UL | cast(ulong)s2.iters;
    }
    digest = foldSolution(digest, s2, &g_ws.x[0], 320);

    // Problem 3: Underdetermined consistent system (M = 200, N = 500) solved with Craig's CGNE
    buildUnderdeterminedSystem(g_ws.mat, 200, 500, 0x55aa55aa11223344UL);
    for (uint j = 0; j < 500; j++) {
        g_ws.x_true[j] = 0.3 + 0.9 * (cast(double)(splitmix64(rng) % 1000) / 1000.0);
    }
    matvecA(g_ws.mat, &g_ws.x_true[0], &g_ws.b[0]);

    SolverStats s3 = solveCGNE(g_ws, 1500, 1e-11);
    if (!s3.converged || s3.normal_rel_res > 1e-9) {
        return 0xDEAD000400000000UL | cast(ulong)s3.iters;
    }
    // Minimum-norm property check: ||x_cgne||_2 <= ||x_true||_2 + eps
    double norm_cgne = vecNorm2(500, &g_ws.x[0]);
    double norm_true = vecNorm2(500, &g_ws.x_true[0]);
    if (norm_cgne > norm_true + 1e-8) {
        return 0xDEAD000500000000UL;
    }
    digest = foldSolution(digest, s3, &g_ws.x[0], 500);

    return digest;
}
