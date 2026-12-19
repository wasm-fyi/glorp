module suite;

import complex_math;
import feast;

extern(C) @nogc nothrow:

private __gshared FeastWorkspace g_ws;

ulong fnv1a64(ulong h, ulong v) {
    return (h ^ v) * 1099511628211UL;
}

private ulong quantize_f64(double v, double scale) {
    long q = cast(long)(v >= 0.0 ? (v * scale + 0.5) : (v * scale - 0.5));
    return cast(ulong)q;
}

private void zero_mat(int n, double* M) {
    for (int i = 0; i < n * n; i++) M[i] = 0.0;
}

// KAT 1: 1D Discrete Laplacian n=48, exact eigenvalues 2 - 2*cos(p*pi/49), p=1..48
bool verify_kat_laplacian(ulong* hash) {
    int n = 48;
    int m0 = 14;
    zero_mat(n, g_ws.A.ptr);
    for (int i = 0; i < n; i++) {
        g_ws.A[i * n + i] = 2.0;
        if (i > 0) g_ws.A[i * n + i - 1] = -1.0;
        if (i + 1 < n) g_ws.A[i * n + i + 1] = -1.0;
    }

    double emin = 0.35;
    double emax = 1.35;
    init_subspace(&g_ws, n, m0, 0x123456789ABCDEF0UL);
    FeastResult res = feast_solve(&g_ws, n, m0, emin, emax, 0.75, 8, false, 12, 1e-10);
    if (!res.converged || res.max_res > 1e-10) {
        return false;
    }

    // Compute exact analytical eigenvalues inside [emin, emax]
    double[MAX_M0] exact;
    int exact_cnt = 0;
    for (int p = 1; p <= n; p++) {
        double s, c;
        dsincos(PI * cast(double)p / cast(double)(n + 1), &s, &c);
        double lam = 2.0 - 2.0 * c;
        if (lam >= emin && lam <= emax) {
            exact[exact_cnt++] = lam;
        }
    }

    if (res.n_inside != exact_cnt) {
        return false;
    }

    for (int i = 0; i < exact_cnt; i++) {
        if (dabs(g_ws.interior_evals[i] - exact[i]) > 1e-9) {
            return false;
        }
        *hash = fnv1a64(*hash, quantize_f64(g_ws.interior_evals[i], 1e8));
    }
    *hash = fnv1a64(*hash, cast(ulong)res.n_inside);
    return true;
}

// KAT 2: Generalized FEM stiffness/mass eigenproblem A*x = lam*B*x, n=36
bool verify_kat_generalized_fem(ulong* hash) {
    int n = 36;
    int m0 = 12;
    zero_mat(n, g_ws.A.ptr);
    zero_mat(n, g_ws.B.ptr);
    for (int i = 0; i < n; i++) {
        g_ws.A[i * n + i] = 2.0;
        g_ws.B[i * n + i] = 4.0 / 6.0;
        if (i > 0) {
            g_ws.A[i * n + i - 1] = -1.0;
            g_ws.B[i * n + i - 1] = 1.0 / 6.0;
        }
        if (i + 1 < n) {
            g_ws.A[i * n + i + 1] = -1.0;
            g_ws.B[i * n + i + 1] = 1.0 / 6.0;
        }
    }

    double emin = 0.45;
    double emax = 2.15;
    init_subspace(&g_ws, n, m0, 0xCAFEBABE11223344UL);
    FeastResult res = feast_solve(&g_ws, n, m0, emin, emax, 0.85, 8, true, 12, 1e-10);
    if (!res.converged || res.max_res > 1e-10 || res.n_inside < 5) {
        return false;
    }

    for (int i = 0; i < res.n_inside; i++) {
        *hash = fnv1a64(*hash, quantize_f64(g_ws.interior_evals[i], 1e8));
    }
    *hash = fnv1a64(*hash, cast(ulong)res.n_inside);
    return true;
}

// Heavy sweep: 2D 5-point discrete Laplacian (7x8 = 56 nodes) sliced across 2 spectral windows
// and a dense symmetric coupled oscillator matrix (n=60)
bool run_spectral_sweeps(ulong* hash) {
    // 1. 7x8 2D Laplacian (n = 56)
    int nx = 7;
    int ny = 8;
    int n = nx * ny;
    zero_mat(n, g_ws.A.ptr);
    for (int y = 0; y < ny; y++) {
        for (int x = 0; x < nx; x++) {
            int u = y * nx + x;
            g_ws.A[u * n + u] = 4.0;
            if (x > 0)      g_ws.A[u * n + (u - 1)] = -1.0;
            if (x + 1 < nx) g_ws.A[u * n + (u + 1)] = -1.0;
            if (y > 0)      g_ws.A[u * n + (u - nx)] = -1.0;
            if (y + 1 < ny) g_ws.A[u * n + (u + nx)] = -1.0;
        }
    }

    immutable double[2] lo2d = [0.85, 2.25];
    immutable double[2] hi2d = [1.75, 3.15];
    for (int w = 0; w < 2; w++) {
        init_subspace(&g_ws, n, 14, 0xA1B2C3D400000001UL + cast(ulong)w * 997UL);
        FeastResult res = feast_solve(&g_ws, n, 14, lo2d[w], hi2d[w], 0.80, 16, false, 14, 1e-10);
        if (!res.converged || res.n_inside < 4 || res.max_res > 1e-9) {
            return false;
        }
        for (int i = 0; i < res.n_inside; i++) {
            *hash = fnv1a64(*hash, quantize_f64(g_ws.interior_evals[i], 1e8));
        }
        *hash = fnv1a64(*hash, cast(ulong)res.n_inside);
    }

    // 2. Dense symmetric positive-definite harmonic matrix n=60 with decaying off-diagonal coupling
    int nd = 60;
    zero_mat(nd, g_ws.A.ptr);
    for (int i = 0; i < nd; i++) {
        g_ws.A[i * nd + i] = 3.5 + 0.12 * cast(double)i;
        for (int j = i + 1; j < nd; j++) {
            double s, c;
            dsincos(0.37 * cast(double)(i + 1) + 0.71 * cast(double)(j + 1), &s, &c);
            double dist = cast(double)(j - i);
            double v = (0.45 * c) / (1.0 + 0.35 * dist * dist);
            g_ws.A[i * nd + j] = v;
            g_ws.A[j * nd + i] = v;
        }
    }

    init_subspace(&g_ws, nd, 14, 0x5566778899AABBCCUL);
    FeastResult res_d = feast_solve(&g_ws, nd, 14, 4.2, 5.8, 0.85, 8, false, 14, 1e-10);
    if (!res_d.converged || res_d.n_inside < 4 || res_d.max_res > 1e-9) {
        return false;
    }
    for (int i = 0; i < res_d.n_inside; i++) {
        *hash = fnv1a64(*hash, quantize_f64(g_ws.interior_evals[i], 1e8));
    }
    *hash = fnv1a64(*hash, cast(ulong)res_d.n_inside);
    return true;
}
