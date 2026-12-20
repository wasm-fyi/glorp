module main;

import math_util;
import lbfgsb_types;
import lbfgsb_solver;
import problems;

__gshared LbfgsbWorkspace gWs;

private void hashSolution(ref ulong h, const LbfgsbWorkspace* ws, const LbfgsbResult* res) {
    h = fnv64(h, cast(ulong)res.iter);
    h = fnv64(h, cast(ulong)res.activeBounds);
    h = fnv64(h, cast(ulong)(res.converged ? 1 : 0));
    h = fnv64(h, cast(ulong)cast(long)(res.f * 1e6));
    h = fnv64(h, cast(ulong)cast(long)(res.pgNorm * 1e8));
    for (int i = 0; i < ws.n; i++) {
        h = fnv64(h, cast(ulong)cast(long)(ws.x[i] * 1e6));
    }
}

private bool verifyKATs(ref ulong h) {
    // 1. Separable quadratic with active bounds: target = +-2.5, bounds [-1.0, 1.5]
    // Exact KKT solution: x_even = 1.5 (upper bound), x_odd = -1.0 (lower bound)
    enum int n1 = 12;
    double[n1] x0;
    double[n1] l;
    double[n1] u;
    ubyte[n1] bt;
    for (int i = 0; i < n1; i++) {
        x0[i] = 0.25;
        l[i] = -1.0;
        u[i] = 1.5;
        bt[i] = BOUND_BOTH;
    }
    LbfgsbConfig cfg;
    cfg.m = 6;
    cfg.maxIter = 100;
    cfg.pgtol = 1e-10;
    cfg.factr = 1e3;

    auto res1 = solveLbfgsB(&gWs, n1, x0.ptr, l.ptr, u.ptr, bt.ptr, &evalSepQuad, 0, cfg);
    if (!res1.converged || res1.activeBounds != n1 || res1.pgNorm > 1e-9) {
        return false;
    }
    for (int i = 0; i < n1; i++) {
        double expected = (i & 1) == 0 ? 1.5 : -1.0;
        if (dabs(gWs.x[i] - expected) > 1e-8) return false;
    }
    hashSolution(h, &gWs, &res1);

    // 2. Unconstrained-like 8D Rosenbrock inside [-5, 5]^8 -> exact optimum (1, 1, ..., 1) with f = 0
    for (int i = 0; i < 8; i++) {
        x0[i] = (i & 1) == 0 ? -1.2 : 1.0;
        l[i] = -5.0;
        u[i] = 5.0;
        bt[i] = BOUND_BOTH;
    }
    cfg.m = 8;
    cfg.maxIter = 200;
    cfg.pgtol = 1e-7;
    cfg.factr = 1e4;
    auto res2 = solveLbfgsB(&gWs, 8, x0.ptr, l.ptr, u.ptr, bt.ptr, &evalExtRosenbrock, 0, cfg);
    if (res2.f > 1e-9) return false;
    for (int i = 0; i < 8; i++) {
        if (dabs(gWs.x[i] - 1.0) > 1e-4) return false;
    }
    hashSolution(h, &gWs, &res2);
    return true;
}

extern (C) ulong benchmark() {
    ulong h = 14695981039346656037UL;
    if (!verifyKATs(h)) {
        return 0xDEAD0001UL;
    }

    double[MAX_N] x0;
    double[MAX_N] l;
    double[MAX_N] u;
    ubyte[MAX_N] bt;

    LbfgsbConfig cfg;
    cfg.m = 8;
    cfg.maxIter = 180;
    cfg.pgtol = 1e-7;
    cfg.factr = 1e6;

    // Problem 1: Box-constrained Extended Rosenbrock (n = 32) with tight odd-index bounds
    {
        enum int n = 32;
        for (int i = 0; i < n; i++) {
            x0[i] = (i & 1) == 0 ? -1.1 : 0.6;
            l[i] = (i % 4 == 0) ? 0.2 : -2.5;
            u[i] = (i % 3 == 1) ? 0.85 : 2.5;
            bt[i] = BOUND_BOTH;
        }
        auto res = solveLbfgsB(&gWs, n, x0.ptr, l.ptr, u.ptr, bt.ptr, &evalExtRosenbrock, 0, cfg);
        if (res.pgNorm > 1e-4) return 0xDEAD0002UL;
        hashSolution(h, &gWs, &res);
    }

    // Problem 2: 2D Elastic Membrane Obstacle PDE (10x10 = 100 variables)
    {
        enum int side = 10;
        enum int n = side * side;
        for (int r = 0; r < side; r++) {
            for (int c = 0; c < side; c++) {
                int idx = r * side + c;
                double dx = cast(double)c - 4.5;
                double dy = cast(double)r - 4.5;
                double obs = 0.08 - 0.008 * (dx * dx + dy * dy);
                l[idx] = obs > 0.01 ? obs : 0.01;
                u[idx] = 0.14;
                bt[idx] = BOUND_BOTH;
                x0[idx] = 0.09;
            }
        }
        auto res = solveLbfgsB(&gWs, n, x0.ptr, l.ptr, u.ptr, bt.ptr, &evalObstaclePDE, side, cfg);
        if (res.pgNorm > 1e-5) return 0xDEAD0003UL;
        hashSolution(h, &gWs, &res);
    }

    // Problem 3: Broyden Tridiagonal (n = 48) with upper & lower mixed bounds
    {
        enum int n = 48;
        for (int i = 0; i < n; i++) {
            x0[i] = -0.8;
            l[i] = -1.5;
            u[i] = -0.25;
            bt[i] = ((i % 3) == 0) ? BOUND_UPPER : BOUND_BOTH;
        }
        auto res = solveLbfgsB(&gWs, n, x0.ptr, l.ptr, u.ptr, bt.ptr, &evalBroydenTridiag, 0, cfg);
        if (res.pgNorm > 1e-4) return 0xDEAD0004UL;
        hashSolution(h, &gWs, &res);
    }

    // Problem 4: Box-constrained L2-Regularized Logistic Regression (n = 36, 48 samples)
    {
        enum int n = 36;
        for (int i = 0; i < n; i++) {
            x0[i] = 0.0;
            l[i] = (i & 1) == 0 ? 0.0 : -0.75;
            u[i] = 0.75;
            bt[i] = BOUND_BOTH;
        }
        auto res = solveLbfgsB(&gWs, n, x0.ptr, l.ptr, u.ptr, bt.ptr, &evalBoxedLogistic, 48, cfg);
        if (res.pgNorm > 1e-5) return 0xDEAD0005UL;
        hashSolution(h, &gWs, &res);
    }

    // Problem 5: Trigonometric smooth test (n = 32)
    {
        enum int n = 32;
        for (int i = 0; i < n; i++) {
            x0[i] = 1.0 / cast(double)n;
            l[i] = -0.5;
            u[i] = 0.5;
            bt[i] = BOUND_BOTH;
        }
        auto res = solveLbfgsB(&gWs, n, x0.ptr, l.ptr, u.ptr, bt.ptr, &evalTrigonometric, 0, cfg);
        if (res.pgNorm > 1e-4) return 0xDEAD0006UL;
        hashSolution(h, &gWs, &res);
    }

    return h;
}
