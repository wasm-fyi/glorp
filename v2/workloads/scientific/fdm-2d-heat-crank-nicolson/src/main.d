module main;

import math_pure;
import adi_solver;

@nogc nothrow:

__gshared HeatGrid g_grid = void;

pragma(inline, true)
ulong fnv1a64(ulong h, ulong v) {
    ulong x = h;
    ulong w = v;
    for (int i = 0; i < 8; ++i) {
        x = (x ^ (w & 0xFFUL)) * 1099511628211UL;
        w >>= 8;
    }
    return x;
}

pragma(inline, true)
ulong quant64(double v, double scale) {
    return cast(ulong)roundI64(v * scale);
}

void resetGrid(HeatGrid* g) {
    for (size_t i = 0; i < N * N; ++i) {
        g.u[i] = 0.0;
        g.uHalf[i] = 0.0;
        g.src[i] = 0.0;
    }
}

extern(C) ulong benchmark() {
    ulong h = 14695981039346656037UL;
    double dx = 1.0 / cast(double)(N - 1);

    // Scenario 1: Exact Dirichlet eigenmode u(x,y,0) = sin(pi*x)*sin(pi*y), no source.
    resetGrid(&g_grid);
    for (size_t y = 0; y < N; ++y) {
        double py = sinF64(PI * cast(double)y * dx);
        for (size_t x = 0; x < N; ++x) {
            double px = sinF64(PI * cast(double)x * dx);
            g_grid.u[y * N + x] = px * py;
        }
    }
    double alpha1 = 0.08;
    double dt1 = 0.005;
    int steps1 = 36;
    double r1 = alpha1 * dt1 / (2.0 * dx * dx);
    for (int s = 0; s < steps1; ++s) {
        adiStep(&g_grid, r1, r1, 0.5 * dt1);
    }

    double tEnd1 = cast(double)steps1 * dt1;
    double decayExact = expF64(-2.0 * PI * PI * alpha1 * tEnd1);
    double errSq = 0.0;
    for (size_t y = 0; y < N; ++y) {
        double py = sinF64(PI * cast(double)y * dx);
        for (size_t x = 0; x < N; ++x) {
            double px = sinF64(PI * cast(double)x * dx);
            double diff = g_grid.u[y * N + x] - decayExact * px * py;
            errSq += diff * diff;
        }
    }
    double l2Err = sqrtF64(errSq / cast(double)(N * N));
    if (l2Err > 1e-3) {
        return 0xDEAD0001UL;
    }

    double e1, l2_1, max1;
    computeFieldStats(&g_grid, &e1, &l2_1, &max1);
    h = fnv1a64(h, quant64(l2Err, 1e10));
    h = fnv1a64(h, quant64(e1, 1e6));
    h = fnv1a64(h, quant64(max1, 1e8));

    // Scenario 2: Multi-hotspot transient heat conduction with localized sources + anisotropic diffusivity
    resetGrid(&g_grid);
    struct Hotspot { double cx, cy, amp, invSig2; }
    Hotspot[4] spots = [
        Hotspot(0.28, 0.32, 3.2, 65.0),
        Hotspot(0.72, 0.25, 2.4, 80.0),
        Hotspot(0.65, 0.74, 3.8, 55.0),
        Hotspot(0.30, 0.70, 2.0, 90.0),
    ];

    for (size_t y = 0; y < N; ++y) {
        double fy = cast(double)y * dx;
        for (size_t x = 0; x < N; ++x) {
            double fx = cast(double)x * dx;
            double u0 = 0.5 * sinF64(2.0 * PI * fx) * sinF64(PI * fy);
            double q = 0.0;
            for (int k = 0; k < 4; ++k) {
                double ddx = fx - spots[k].cx;
                double ddy = fy - spots[k].cy;
                double gval = spots[k].amp * expF64(-spots[k].invSig2 * (ddx * ddx + ddy * ddy));
                u0 += 0.35 * gval;
                q += 4.5 * gval;
            }
            if (x == 0 || x == N - 1 || y == 0 || y == N - 1) {
                double bc = 0.25 * (1.0 - fx) + 0.15 * sinF64(PI * fy);
                g_grid.u[y * N + x] = bc;
                g_grid.uHalf[y * N + x] = bc;
            } else {
                g_grid.u[y * N + x] = u0;
                g_grid.src[y * N + x] = q;
            }
        }
    }

    double alphaX = 0.11;
    double alphaY = 0.07;
    double dt2 = 0.004;
    int steps2 = 60;
    double rx2 = alphaX * dt2 / (2.0 * dx * dx);
    double ry2 = alphaY * dt2 / (2.0 * dx * dx);

    for (int s = 0; s < steps2; ++s) {
        adiStep(&g_grid, rx2, ry2, 0.5 * dt2);
        if ((s % 15) == 14) {
            double e, l2, mx;
            computeFieldStats(&g_grid, &e, &l2, &mx);
            h = fnv1a64(h, quant64(e, 1e6));
            h = fnv1a64(h, quant64(l2, 1e7));
            h = fnv1a64(h, quant64(mx, 1e7));
        }
    }

    for (size_t i = 0; i < N * N; i += 7) {
        h = fnv1a64(h, quant64(g_grid.u[i], 1e7));
    }

    return h;
}
