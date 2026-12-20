module adi_solver;

import core.simd;
import math_pure;

@nogc nothrow:

enum size_t N = 64; // 64x64 grid: boundaries at 0 and N-1, interior 1..N-2 (62x62)
enum size_t M_INT = N - 2;

pragma(inline, true)
double2 splat2(double v) {
    double2 r;
    r[0] = v;
    r[1] = v;
    return r;
}

struct HeatGrid {
    align(16) double[N * N] u;
    align(16) double[N * N] uHalf;
    align(16) double[N * N] src;
    align(16) double[M_INT] thCPrime;
    align(16) double[M_INT] thD;
}

/// Precompute Thomas forward-elimination multipliers for constant tridiagonal matrix
/// (-r, 1 + 2r, -r) of size M_INT.
void precomputeThomasFactors(double r, double* cPrime) {
    double b = 1.0 + 2.0 * r;
    double a = -r;
    double c = -r;
    cPrime[0] = c / b;
    for (size_t i = 1; i < M_INT - 1; ++i) {
        double denom = b - a * cPrime[i - 1];
        cPrime[i] = c / denom;
    }
}

/// Peaceman-Rachford ADI full step from t^n -> t^{n+1}:
/// Half-step 1 (implicit X, explicit Y):
///   (1 - rx*dxx) u^{n+1/2} = (1 + ry*dyy) u^n + 0.5*dt*src
/// Half-step 2 (explicit X, implicit Y):
///   (1 - ry*dyy) u^{n+1}   = (1 + rx*dxx) u^{n+1/2} + 0.5*dt*src
void adiStep(HeatGrid* g, double rx, double ry, double halfDt) {
    double aX = -rx;
    double bX = 1.0 + 2.0 * rx;
    double aY = -ry;
    double bY = 1.0 + 2.0 * ry;

    double2 vRy = splat2(ry);
    double2 vOneMinus2Ry = splat2(1.0 - 2.0 * ry);
    double2 vHalfDt = splat2(halfDt);

    // Precompute X-sweep Thomas factors
    precomputeThomasFactors(rx, g.thCPrime.ptr);

    // Half-step 1: sweep each interior row y = 1 .. N-2
    for (size_t y = 1; y <= M_INT; ++y) {
        size_t row = y * N;
        size_t rowUp = (y - 1) * N;
        size_t rowDn = (y + 1) * N;

        // Build RHS vector using SIMD128 double2 across interior x = 1..M_INT (62 = 31 pairs)
        for (size_t x = 1; x <= M_INT; x += 2) {
            double2 vc;
            vc[0] = g.u[row + x];
            vc[1] = g.u[row + x + 1];
            double2 vu;
            vu[0] = g.u[rowUp + x];
            vu[1] = g.u[rowUp + x + 1];
            double2 vd;
            vd[0] = g.u[rowDn + x];
            vd[1] = g.u[rowDn + x + 1];
            double2 vq;
            vq[0] = g.src[row + x];
            vq[1] = g.src[row + x + 1];

            double2 rhs = vOneMinus2Ry * vc + vRy * (vu + vd) + vHalfDt * vq;
            g.thD[x - 1] = rhs[0];
            g.thD[x] = rhs[1];
        }
        // Dirichlet boundary terms at x=0 and x=N-1
        g.thD[0] += rx * g.uHalf[row];
        g.thD[M_INT - 1] += rx * g.uHalf[row + N - 1];

        // Thomas forward substitution
        g.thD[0] /= bX;
        for (size_t i = 1; i < M_INT; ++i) {
            double denom = bX - aX * g.thCPrime[i - 1];
            g.thD[i] = (g.thD[i] - aX * g.thD[i - 1]) / denom;
        }
        // Back substitution into uHalf[row + 1 .. row + M_INT]
        g.uHalf[row + M_INT] = g.thD[M_INT - 1];
        for (size_t k = M_INT - 1; k > 0; --k) {
            size_t i = k - 1;
            g.uHalf[row + 1 + i] = g.thD[i] - g.thCPrime[i] * g.uHalf[row + 2 + i];
        }
    }

    // Half-step 2: sweep each interior column x = 1 .. N-2
    precomputeThomasFactors(ry, g.thCPrime.ptr);
    double2 vRx = splat2(rx);
    double2 vOneMinus2Rx = splat2(1.0 - 2.0 * rx);

    for (size_t x = 1; x <= M_INT; ++x) {
        // Explicit X-operator along column x using SIMD128 double2 for pairs of y
        for (size_t y = 1; y <= M_INT; y += 2) {
            size_t idx0 = y * N + x;
            size_t idx1 = (y + 1) * N + x;

            double2 vc;
            vc[0] = g.uHalf[idx0];
            vc[1] = g.uHalf[idx1];
            double2 vl;
            vl[0] = g.uHalf[idx0 - 1];
            vl[1] = g.uHalf[idx1 - 1];
            double2 vr;
            vr[0] = g.uHalf[idx0 + 1];
            vr[1] = g.uHalf[idx1 + 1];
            double2 vq;
            vq[0] = g.src[idx0];
            vq[1] = g.src[idx1];

            double2 rhs = vOneMinus2Rx * vc + vRx * (vl + vr) + vHalfDt * vq;
            g.thD[y - 1] = rhs[0];
            g.thD[y] = rhs[1];
        }
        g.thD[0] += ry * g.u[x];
        g.thD[M_INT - 1] += ry * g.u[(N - 1) * N + x];

        g.thD[0] /= bY;
        for (size_t i = 1; i < M_INT; ++i) {
            double denom = bY - aY * g.thCPrime[i - 1];
            g.thD[i] = (g.thD[i] - aY * g.thD[i - 1]) / denom;
        }
        g.u[M_INT * N + x] = g.thD[M_INT - 1];
        for (size_t k = M_INT - 1; k > 0; --k) {
            size_t i = k - 1;
            g.u[(i + 1) * N + x] = g.thD[i] - g.thCPrime[i] * g.u[(i + 2) * N + x];
        }
    }
}

void computeFieldStats(const HeatGrid* g, double* outEnergy, double* outL2, double* outMax) {
    double2 sumE = splat2(0.0);
    double2 sumSq = splat2(0.0);
    double maxV = 0.0;
    for (size_t i = 0; i < N * N; i += 2) {
        double2 v;
        v[0] = g.u[i];
        v[1] = g.u[i + 1];
        sumE += v;
        sumSq += v * v;
        if (absF64(v[0]) > maxV) maxV = absF64(v[0]);
        if (absF64(v[1]) > maxV) maxV = absF64(v[1]);
    }
    *outEnergy = sumE[0] + sumE[1];
    *outL2 = sqrtF64((sumSq[0] + sumSq[1]) / cast(double)(N * N));
    *outMax = maxV;
}
