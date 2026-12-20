module aberth;

import math_det;
import complex64;

@nogc nothrow:

enum int MAX_DEG = 32;

struct PolyResult {
    int degree;
    int iters;
    double maxResidual;
    double vietaSumErr;
    double vietaProdErr;
    C64[MAX_DEG] roots;
}

// Evaluate monic polynomial P(z) = sum_{k=0..n} a[k] z^k and P'(z)
// Uses reversed Horner on w = 1/z when |z| > 1.0 to avoid overflow at degree 32.
void evalPolyAndDeriv(const(C64)* a, int n, C64 z, out C64 pVal, out C64 dVal, out double bErr) {
    double az = cAbs(z);
    if (az <= 1.0) {
        C64 p = a[n];
        C64 dp = C64(0.0, 0.0);
        double err = cAbs(p);
        for (int k = n - 1; k >= 0; k--) {
            dp = cAdd(cMul(dp, z), p);
            p = cAdd(cMul(p, z), a[k]);
            err = err * az + cAbs(p);
        }
        pVal = p;
        dVal = dp;
        bErr = err;
    } else {
        // w = 1/z, P(z) = z^n * Q(w) where Q(w) = sum_{k=0..n} a[n-k] w^k
        // P'(z) = n * z^{n-1} * Q(w) - z^{n-2} * Q'(w)
        // Thus P(z) / P'(z) = z / (n - w * Q'(w) / Q(w))
        // We compute Q(w) and Q'(w) without forming z^n!
        C64 w = cDiv(C64(1.0, 0.0), z);
        double aw = cAbs(w);
        C64 q = a[0];
        C64 dq = C64(0.0, 0.0);
        double err = cAbs(q);
        for (int k = 1; k <= n; k++) {
            dq = cAdd(cMul(dq, w), q);
            q = cAdd(cMul(q, w), a[k]);
            err = err * aw + cAbs(q);
        }
        // Return unscaled Q and n*Q - w*Q' with same ratio P/P' = z * Q / (n*Q - w*Q')
        // Note: |P(z)| check uses actual scale only when needed.
        pVal = q;
        // dVal such that pVal / dVal == P(z) / P'(z):
        // pVal / dVal = z * Q / (n*Q - w*Q') => dVal = (n*Q - w*Q') / z = (n*Q - w*Q') * w
        dVal = cMul(cSub(cScale(q, cast(double)n), cMul(w, dq)), w);
        bErr = err;
    }
}

// Direct Horner for final residual check |P(z)| / (sum |a_k| |z|^k)
double evalNormalizedResidual(const(C64)* a, int n, C64 z) {
    double az = cAbs(z);
    if (az <= 1.0) {
        C64 p = a[n];
        double bound = cAbs(a[n]);
        for (int k = n - 1; k >= 0; k--) {
            p = cAdd(cMul(p, z), a[k]);
            bound = bound * az + cAbs(a[k]);
        }
        return bound > 0.0 ? cAbs(p) / bound : cAbs(p);
    } else {
        C64 w = cDiv(C64(1.0, 0.0), z);
        double aw = cAbs(w);
        C64 q = a[0];
        double bound = cAbs(a[0]);
        for (int k = 1; k <= n; k++) {
            q = cAdd(cMul(q, w), a[k]);
            bound = bound * aw + cAbs(a[k]);
        }
        return bound > 0.0 ? cAbs(q) / bound : cAbs(q);
    }
}

// Evaluate Newton/Laguerre step when Aberth denominator degrades
C64 laguerreStep(const(C64)* a, int n, C64 z) {
    C64 p = a[n];
    C64 dp = C64(0.0, 0.0);
    C64 d2p = C64(0.0, 0.0);
    for (int k = n - 1; k >= 0; k--) {
        d2p = cAdd(cMul(d2p, z), dp);
        dp = cAdd(cMul(dp, z), p);
        p = cAdd(cMul(p, z), a[k]);
    }
    d2p = cScale(d2p, 2.0);
    if (cAbs(p) < 1e-30) return C64(0.0, 0.0);
    C64 g = cDiv(dp, p);
    C64 g2 = cMul(g, g);
    C64 h = cSub(g2, cDiv(d2p, p));
    double nf = cast(double)n;
    C64 disc = cSqrt(cScale(cSub(cScale(h, nf), g2), nf - 1.0));
    C64 dPlus = cAdd(g, disc);
    C64 dMinus = cSub(g, disc);
    C64 denom = cAbs(dPlus) >= cAbs(dMinus) ? dPlus : dMinus;
    if (cAbs(denom) < 1e-24) return C64(0.0, 0.0);
    return cDiv(C64(nf, 0.0), denom);
}

bool solveAberthEhrlich(const(C64)* rawCoeffs, int degree, out PolyResult res) {
    res.degree = degree;
    res.iters = 0;
    if (degree <= 0 || degree > MAX_DEG) return false;

    C64[MAX_DEG + 1] a;
    C64 lead = rawCoeffs[degree];
    if (cAbs(lead) < 1e-24) return false;
    for (int k = 0; k <= degree; k++) {
        a[k] = cDiv(rawCoeffs[k], lead);
    }

    // Root radius upper bound: R = 1 + max_{0 <= k < n} |a_k| (Cauchy)
    // Refined with Fujiwara bound: 2 * max_{1 <= k <= n} |a_{n-k}|^(1/k)
    double fuji = 0.0;
    for (int k = 1; k <= degree; k++) {
        double m = cAbs(a[degree - k]);
        if (m > 0.0) {
            double v = detNthRoot(m, k);
            if (k == degree) v *= 0.5;
            if (v > fuji) fuji = v;
        }
    }
    double rInit = 2.0 * fuji;
    if (rInit < 0.25) rInit = 0.25;

    // Asymmetric circle centered at root centroid -a_{n-1} / n
    C64 center = cScale(a[degree - 1], -1.0 / cast(double)degree);
    enum double TWO_PI = 6.28318530717958647692;
    for (int i = 0; i < degree; i++) {
        double ang = TWO_PI * cast(double)i / cast(double)degree + 0.371289;
        double rad = rInit * (1.0 + 0.05 * detSin(3.0 * ang));
        res.roots[i] = cAdd(center, C64(rad * detCos(ang), rad * detSin(ang)));
    }

    bool[MAX_DEG] converged;
    for (int i = 0; i < degree; i++) converged[i] = false;

    enum int MAX_ITERS = 96;
    for (int iter = 0; iter < MAX_ITERS; iter++) {
        res.iters = iter + 1;
        int convCount = 0;

        for (int i = 0; i < degree; i++) {
            C64 zi = res.roots[i];
            double normRes = evalNormalizedResidual(a.ptr, degree, zi);
            if (normRes < 1e-13) {
                converged[i] = true;
                convCount++;
                continue;
            }
            converged[i] = false;

            C64 pVal, dVal;
            double bErr;
            evalPolyAndDeriv(a.ptr, degree, zi, pVal, dVal, bErr);

            double dMag = cAbs(dVal);
            if (dMag < 1e-24) {
                // Derivative vanished (near multiple root or critical point): Laguerre step
                C64 step = laguerreStep(a.ptr, degree, zi);
                res.roots[i] = cSub(zi, step);
                continue;
            }

            C64 w = cDiv(pVal, dVal);
            C64 repel = C64(0.0, 0.0);
            for (int j = 0; j < degree; j++) {
                if (j == i) continue;
                C64 diff = cSub(zi, res.roots[j]);
                if (cAbs2(diff) > 1e-28) {
                    repel = cAdd(repel, cDiv(C64(1.0, 0.0), diff));
                }
            }

            C64 denom = cSub(C64(1.0, 0.0), cMul(w, repel));
            C64 delta;
            if (cAbs(denom) > 1e-10) {
                delta = cDiv(w, denom);
            } else {
                delta = w;
            }

            // Cap oversized initial jumps
            double dNorm = cAbs(delta);
            double maxJump = 4.0 * rInit;
            if (dNorm > maxJump) {
                delta = cScale(delta, maxJump / dNorm);
            }
            res.roots[i] = cSub(zi, delta);
        }

        if (convCount == degree) break;
    }

    // Sort roots deterministically by (round(re), im) via insertion sort for invariant hashing
    for (int i = 1; i < degree; i++) {
        C64 key = res.roots[i];
        int j = i - 1;
        while (j >= 0 && (res.roots[j].re > key.re + 1e-10 ||
               (detFabs(res.roots[j].re - key.re) <= 1e-10 && res.roots[j].im > key.im))) {
            res.roots[j + 1] = res.roots[j];
            j--;
        }
        res.roots[j + 1] = key;
    }

    double maxR = 0.0;
    C64 rootSum = C64(0.0, 0.0);
    C64 rootProd = C64(1.0, 0.0);
    for (int i = 0; i < degree; i++) {
        double nr = evalNormalizedResidual(a.ptr, degree, res.roots[i]);
        if (nr > maxR) maxR = nr;
        rootSum = cAdd(rootSum, res.roots[i]);
        rootProd = cMul(rootProd, res.roots[i]);
    }
    res.maxResidual = maxR;

    C64 expSum = cScale(a[degree - 1], -1.0);
    res.vietaSumErr = cAbs(cSub(rootSum, expSum));
    C64 expProd = (degree & 1) == 0 ? a[0] : cScale(a[0], -1.0);
    res.vietaProdErr = cAbs(cSub(rootProd, expProd));

    return maxR < 1e-9;
}
