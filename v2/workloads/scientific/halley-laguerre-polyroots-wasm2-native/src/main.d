module main;

import math_det;
import complex64;
import aberth;

extern(C) @nogc nothrow:

// Deterministic SplitMix64 PRNG for complex polynomial test cases
ulong splitmix64(ref ulong state) {
    state += 0x9e3779b97f4a7c15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL;
    z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
    return z ^ (z >> 31);
}

double randUnit(ref ulong state) {
    ulong r = splitmix64(state) >> 11;
    return (cast(double)r * (1.0 / 9007199254740992.0)) * 2.0 - 1.0;
}

// Build monic degree-n polynomial from prescribed complex roots
void buildPolyFromRoots(const(C64)* roots, int n, C64* outCoeffs) {
    for (int i = 0; i <= n; i++) outCoeffs[i] = C64(0.0, 0.0);
    outCoeffs[0] = C64(1.0, 0.0);
    int curDeg = 0;
    for (int k = 0; k < n; k++) {
        C64 rk = roots[k];
        // multiply polynomial by (z - rk)
        outCoeffs[curDeg + 1] = outCoeffs[curDeg];
        for (int j = curDeg; j >= 1; j--) {
            outCoeffs[j] = cSub(outCoeffs[j - 1], cMul(outCoeffs[j], rk));
        }
        outCoeffs[0] = cMul(outCoeffs[0], cScale(rk, -1.0));
        curDeg++;
    }
}

ulong benchmark() {
    ulong h = fnv1aInit();
    C64[MAX_DEG + 1] coeffs;
    C64[MAX_DEG] knownRoots;
    PolyResult res;

    // 1. Exact verification on degree-16 elliptic-ring polynomial built from known roots
    enum double TWO_PI = 6.28318530717958647692;
    for (int k = 0; k < 16; k++) {
        double ang = TWO_PI * cast(double)k / 16.0;
        knownRoots[k] = C64(1.4 * detCos(ang) + 0.15, 0.85 * detSin(ang) - 0.1);
    }
    buildPolyFromRoots(knownRoots.ptr, 16, coeffs.ptr);
    if (!solveAberthEhrlich(coeffs.ptr, 16, res)) return 0xDEAD0001UL;
    if (res.vietaSumErr > 1e-8 || res.vietaProdErr > 1e-7) return 0xDEAD0002UL;
    h = fnv1aMixU64(h, cast(ulong)res.iters);
    for (int i = 0; i < 16; i++) {
        h = fnv1aMixDouble(h, res.roots[i].re);
        h = fnv1aMixDouble(h, res.roots[i].im);
    }

    // 2. Degree-32 perturbed cyclotomic polynomial: z^32 + 0.25*z^17 - (0.3+0.4i)*z^5 + (0.8 - 0.2i)
    for (int i = 0; i <= 32; i++) coeffs[i] = C64(0.0, 0.0);
    coeffs[32] = C64(1.0, 0.0);
    coeffs[17] = C64(0.25, -0.15);
    coeffs[5]  = C64(-0.30, -0.40);
    coeffs[1]  = C64(0.12, 0.08);
    coeffs[0]  = C64(0.80, -0.20);
    if (!solveAberthEhrlich(coeffs.ptr, 32, res)) return 0xDEAD0003UL;
    if (res.vietaSumErr > 1e-8 || res.vietaProdErr > 1e-7) return 0xDEAD0004UL;
    h = fnv1aMixU64(h, cast(ulong)res.iters);
    for (int i = 0; i < 32; i++) {
        h = fnv1aMixDouble(h, res.roots[i].re);
        h = fnv1aMixDouble(h, res.roots[i].im);
    }

    // 3. Degree-16 Chebyshev T_16(z) in monomial basis (all 16 roots real in [-1, 1])
    double[17] tPrev, tCurr, tNext;
    for (int i = 0; i <= 16; i++) { tPrev[i] = 0.0; tCurr[i] = 0.0; tNext[i] = 0.0; }
    tPrev[0] = 1.0;
    tCurr[1] = 1.0;
    for (int deg = 2; deg <= 16; deg++) {
        tNext[0] = -tPrev[0];
        for (int k = 1; k <= deg; k++) {
            tNext[k] = 2.0 * tCurr[k - 1] - tPrev[k];
        }
        for (int k = 0; k <= deg; k++) {
            tPrev[k] = tCurr[k];
            tCurr[k] = tNext[k];
            tNext[k] = 0.0;
        }
    }
    double invLead = 1.0 / tCurr[16];
    for (int i = 0; i <= 16; i++) {
        coeffs[i] = C64(tCurr[i] * invLead, 0.0);
    }
    if (!solveAberthEhrlich(coeffs.ptr, 16, res)) return 0xDEAD0005UL;
    for (int i = 0; i < 16; i++) {
        if (detFabs(res.roots[i].im) > 1e-7) return 0xDEAD0006UL;
        if (detFabs(res.roots[i].re) > 1.0001) return 0xDEAD0007UL;
        h = fnv1aMixDouble(h, res.roots[i].re);
        h = fnv1aMixDouble(h, res.roots[i].im);
    }

    // 4. Degree-32 double-ring polynomial (well-conditioned annulus roots at r=0.75 and r=1.35)
    for (int k = 0; k < 32; k++) {
        double ang = TWO_PI * cast(double)k / 32.0 + 0.11;
        double rad = (k & 1) == 0 ? 0.75 : 1.35;
        knownRoots[k] = C64(rad * detCos(ang), rad * detSin(ang));
    }
    buildPolyFromRoots(knownRoots.ptr, 32, coeffs.ptr);
    if (!solveAberthEhrlich(coeffs.ptr, 32, res)) return 0xDEAD0008UL;
    if (res.vietaSumErr > 1e-7 || res.vietaProdErr > 1e-6) return 0xDEAD0009UL;
    h = fnv1aMixU64(h, cast(ulong)res.iters);
    for (int i = 0; i < 32; i++) {
        h = fnv1aMixDouble(h, res.roots[i].re);
        h = fnv1aMixDouble(h, res.roots[i].im);
    }

    // 4. Four degree-32 deterministic complex polynomials
    ulong rng = 0x517cc1b727220a95UL;
    for (int trial = 0; trial < 4; trial++) {
        coeffs[32] = C64(1.0, 0.0);
        for (int k = 0; k < 32; k++) {
            double s = 0.65 / (1.0 + 0.05 * cast(double)(32 - k));
            coeffs[k] = C64(s * randUnit(rng), s * randUnit(rng));
        }
        if (!solveAberthEhrlich(coeffs.ptr, 32, res)) return 0xDEAD0100UL | cast(ulong)trial;
        if (res.vietaSumErr > 1e-7 || res.vietaProdErr > 1e-6) return 0xDEAD0200UL | cast(ulong)trial;
        h = fnv1aMixU64(h, cast(ulong)res.iters);
        for (int i = 0; i < 32; i++) {
            h = fnv1aMixDouble(h, res.roots[i].re);
            h = fnv1aMixDouble(h, res.roots[i].im);
        }
    }

    return h;
}
