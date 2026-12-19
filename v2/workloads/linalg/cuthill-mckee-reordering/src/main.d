module main;

import graph_rcm;
import banded_chol;

@nogc nothrow:

__gshared CsrGraphMatrix g_A = void;
__gshared CsrGraphMatrix g_A_perm = void;
__gshared RcmWorkspace g_ws = void;
__gshared BandedCholesky g_bc = void;
__gshared int[MAX_N] g_perm = void;
__gshared int[MAX_N] g_inv_perm = void;
__gshared double[MAX_N] g_b = void;
__gshared double[MAX_N] g_b_perm = void;
__gshared double[MAX_N] g_x = void;
__gshared double[MAX_N] g_x_perm = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    h ^= v;
    h *= 1099511628211UL;
    return h;
}

ulong runRcmCase(ulong h, int gx, int gy, ulong seed) {
    buildScrambledMesh(&g_A, &g_ws, g_b.ptr, gx, gy, seed);
    BandwidthMetrics before = computeBandwidthMetrics(&g_A);

    computeRcmPermutation(&g_A, &g_ws, g_perm.ptr, g_inv_perm.ptr);
    permuteCsrMatrix(&g_A, g_perm.ptr, g_inv_perm.ptr, g_b.ptr, &g_A_perm, g_b_perm.ptr);

    BandwidthMetrics after = computeBandwidthMetrics(&g_A_perm);

    // Must achieve dramatic bandwidth & profile reduction
    if (after.bandwidth * 4 >= before.bandwidth || after.profile * 4 >= before.profile) {
        return 0xDEAD0001UL;
    }

    if (!factorBandedCholesky(&g_A_perm, after.bandwidth, &g_bc)) {
        return 0xDEAD0002UL;
    }

    solveBandedCholesky(&g_bc, g_b_perm.ptr, g_x_perm.ptr);
    for (int i = 0; i < g_A.n; ++i) {
        g_x[g_perm[i]] = g_x_perm[i];
    }

    double rel_err = verifyCsrResidual(&g_A, g_x.ptr, g_b.ptr);
    if (!(rel_err < 1e-10)) {
        return 0xDEAD0003UL;
    }

    h = fnv1a64(h, cast(ulong)before.bandwidth);
    h = fnv1a64(h, cast(ulong)before.profile);
    h = fnv1a64(h, cast(ulong)after.bandwidth);
    h = fnv1a64(h, cast(ulong)after.profile);

    for (int i = 0; i < g_A.n; ++i) {
        h = fnv1a64(h, cast(ulong)g_perm[i]);
        double qv = g_x[i] * 1e6;
        if (qv > 1e12) qv = 1e12;
        if (qv < -1e12) qv = -1e12;
        h = fnv1a64(h, cast(ulong)cast(long)qv);
    }
    return h;
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;

    // Case 1: Scrambled 32x16 = 512-node triangulated beam mesh
    h = runRcmCase(h, 32, 16, 0x123456789ABCDEF0UL);
    if (h == 0xDEAD0001UL || h == 0xDEAD0002UL || h == 0xDEAD0003UL) return h;

    // Case 2: Scrambled 20x25 = 500-node triangulated plate mesh
    h = runRcmCase(h, 20, 25, 0xFEDCBA9876543210UL);

    return h;
}
