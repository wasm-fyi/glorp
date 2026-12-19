module linesearch;

import math_util;
import lbfgsb_types;

@nogc nothrow pure:

private double maxFeasibleStep(const LbfgsbWorkspace* ws) {
    double amax = 1e30;
    for (int i = 0; i < ws.n; i++) {
        double di = ws.d[i];
        ubyte bt = ws.boundType[i];
        if (di > 1e-16 && (bt == BOUND_BOTH || bt == BOUND_UPPER)) {
            double s = (ws.u[i] - ws.x[i]) / di;
            if (s < amax) amax = s;
        } else if (di < -1e-16 && (bt == BOUND_LOWER || bt == BOUND_BOTH)) {
            double s = (ws.l[i] - ws.x[i]) / di;
            if (s < amax) amax = s;
        }
    }
    return amax > 0.0 ? amax : 0.0;
}

private void evalAlongRay(LbfgsbWorkspace* ws, EvalFn fn, int param, double alpha,
                          ref double fVal, ref double dPhi, ref int evals) {
    for (int i = 0; i < ws.n; i++) {
        double xi = ws.x[i] + alpha * ws.d[i];
        ubyte bt = ws.boundType[i];
        if ((bt == BOUND_LOWER || bt == BOUND_BOTH) && xi < ws.l[i]) xi = ws.l[i];
        if ((bt == BOUND_UPPER || bt == BOUND_BOTH) && xi > ws.u[i]) xi = ws.u[i];
        ws.xNew[i] = xi;
    }
    fVal = fn(ws.xNew.ptr, ws.gNew.ptr, ws.n, param);
    evals++;
    dPhi = dotProd(ws.gNew.ptr, ws.d.ptr, ws.n);
}

// Strong Wolfe projected line search with safeguarded cubic/quadratic zoom.
bool projectedLineSearch(LbfgsbWorkspace* ws, EvalFn fn, int param,
                         double f0, double dg0, ref double fOut, ref double alphaOut, ref int evals) {
    enum double c1 = 1e-4;
    enum double c2 = 0.9;

    if (dg0 >= 0.0) {
        return false;
    }

    double alphaMax = maxFeasibleStep(ws);
    if (alphaMax <= 1e-15) {
        return false;
    }

    double alphaPrev = 0.0;
    double fPrev = f0;
    double dgPrev = dg0;

    double alpha = dmin(1.0, alphaMax);
    bool bracketing = false;
    double aLo = 0.0, fLo = f0, dgLo = dg0;
    double aHi = alpha, fHi = f0, dgHi = dg0;

    for (int step = 0; step < 24; step++) {
        double fCur = 0.0;
        double dgCur = 0.0;
        evalAlongRay(ws, fn, param, alpha, fCur, dgCur, evals);

        if (fCur > f0 + c1 * alpha * dg0 || (step > 0 && fCur >= fPrev)) {
            aLo = alphaPrev; fLo = fPrev; dgLo = dgPrev;
            aHi = alpha;     fHi = fCur;  dgHi = dgCur;
            bracketing = true;
            break;
        }
        if (dabs(dgCur) <= -c2 * dg0) {
            fOut = fCur;
            alphaOut = alpha;
            return true;
        }
        if (dgCur >= 0.0) {
            aLo = alpha;     fLo = fCur;  dgLo = dgCur;
            aHi = alphaPrev; fHi = fPrev; dgHi = dgPrev;
            bracketing = true;
            break;
        }
        if (alpha >= alphaMax * (1.0 - 1e-12)) {
            // Reached box boundary with Armijo condition satisfied and still descending
            fOut = fCur;
            alphaOut = alpha;
            return true;
        }

        alphaPrev = alpha;
        fPrev = fCur;
        dgPrev = dgCur;
        alpha = dmin(alpha * 2.0, alphaMax);
    }

    if (bracketing) {
        for (int z = 0; z < 24; z++) {
            double da = dabs(aHi - aLo);
            if (da <= 1e-14 * dmax(1.0, aLo + aHi)) {
                break;
            }
            // Safeguarded quadratic / cubic interpolation
            double denom = 2.0 * (fHi - fLo - dgLo * (aHi - aLo));
            double aTrial = 0.5 * (aLo + aHi);
            if (dabs(denom) > 1e-18) {
                double q = aLo - (dgLo * (aHi - aLo) * (aHi - aLo)) / denom;
                double loB = dmin(aLo, aHi) + 0.1 * da;
                double hiB = dmax(aLo, aHi) - 0.1 * da;
                if (q >= loB && q <= hiB) {
                    aTrial = q;
                }
            }

            double fCur = 0.0;
            double dgCur = 0.0;
            evalAlongRay(ws, fn, param, aTrial, fCur, dgCur, evals);

            if (fCur > f0 + c1 * aTrial * dg0 || fCur >= fLo) {
                aHi = aTrial;
                fHi = fCur;
                dgHi = dgCur;
            } else {
                if (dabs(dgCur) <= -c2 * dg0) {
                    fOut = fCur;
                    alphaOut = aTrial;
                    return true;
                }
                if (dgCur * (aHi - aLo) >= 0.0) {
                    aHi = aLo;
                    fHi = fLo;
                    dgHi = dgLo;
                }
                aLo = aTrial;
                fLo = fCur;
                dgLo = dgCur;
            }
        }
    }

    // Fallback to best feasible Armijo point found or simple backtracking
    if (aLo > 0.0 && fLo <= f0 + c1 * aLo * dg0) {
        double fCur = 0.0, dgCur = 0.0;
        evalAlongRay(ws, fn, param, aLo, fCur, dgCur, evals);
        fOut = fCur;
        alphaOut = aLo;
        return true;
    }

    double btAlpha = dmin(0.5, alphaMax);
    for (int k = 0; k < 20; k++) {
        double fCur = 0.0, dgCur = 0.0;
        evalAlongRay(ws, fn, param, btAlpha, fCur, dgCur, evals);
        if (fCur <= f0 + c1 * btAlpha * dg0) {
            fOut = fCur;
            alphaOut = btAlpha;
            return true;
        }
        btAlpha *= 0.5;
    }
    return false;
}
