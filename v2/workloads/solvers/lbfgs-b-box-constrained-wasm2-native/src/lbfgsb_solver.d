module lbfgsb_solver;

import math_util;
import lbfgsb_types;
import cauchy;
import subspace;
import linesearch;

@nogc nothrow pure:

private void updateHistory(LbfgsbWorkspace* ws, const double* s, const double* y) {
    int n = ws.n;
    int m = ws.m;
    double sty = dotProd(s, y, n);
    double yty = dotProd(y, y, n);
    double sts = dotProd(s, s, n);

    // Powell/Byrd curvature safeguard: skip update if s^T y <= 2.2e-16 * ||y||^2
    if (sty <= 1e-12 * dmax(1.0, yty) || sts <= 1e-24) {
        return;
    }

    ws.theta = yty / sty;

    if (ws.curM < m) {
        int idx = ws.curM;
        for (int i = 0; i < n; i++) {
            ws.S[idx][i] = s[i];
            ws.Y[idx][i] = y[i];
        }
        ws.curM++;
    } else {
        // Shift history left by 1
        for (int k = 0; k < m - 1; k++) {
            for (int i = 0; i < n; i++) {
                ws.S[k][i] = ws.S[k + 1][i];
                ws.Y[k][i] = ws.Y[k + 1][i];
            }
            ws.diagSY[k] = ws.diagSY[k + 1];
            for (int j = 0; j < m - 1; j++) {
                ws.SS[k][j] = ws.SS[k + 1][j + 1];
                ws.SY[k][j] = ws.SY[k + 1][j + 1];
            }
        }
        int last = m - 1;
        for (int i = 0; i < n; i++) {
            ws.S[last][i] = s[i];
            ws.Y[last][i] = y[i];
        }
    }

    int cm = ws.curM;
    int newest = cm - 1;
    ws.diagSY[newest] = sty;
    for (int j = 0; j < cm; j++) {
        double ssVal = dotProd(ws.S[newest].ptr, ws.S[j].ptr, n);
        ws.SS[newest][j] = ssVal;
        ws.SS[j][newest] = ssVal;
        ws.SY[newest][j] = dotProd(ws.S[newest].ptr, ws.Y[j].ptr, n);
        ws.SY[j][newest] = dotProd(ws.S[j].ptr, ws.Y[newest].ptr, n);
    }

    buildCompactK(ws);
}

LbfgsbResult solveLbfgsB(LbfgsbWorkspace* ws, int n,
                         const double* x0, const double* l, const double* u, const ubyte* bt,
                         EvalFn fn, int param, LbfgsbConfig cfg) {
    ws.n = n;
    ws.m = cfg.m > MAX_M ? MAX_M : cfg.m;
    ws.curM = 0;
    ws.theta = 1.0;

    for (int i = 0; i < n; i++) {
        ws.l[i] = l[i];
        ws.u[i] = u[i];
        ws.boundType[i] = bt[i];
        double xi = x0[i];
        if ((bt[i] == BOUND_LOWER || bt[i] == BOUND_BOTH) && xi < l[i]) xi = l[i];
        if ((bt[i] == BOUND_UPPER || bt[i] == BOUND_BOTH) && xi > u[i]) xi = u[i];
        ws.x[i] = xi;
    }

    int evals = 1;
    double f = fn(ws.x.ptr, ws.g.ptr, n, param);
    double pgNorm = projGradInfNorm(ws.x.ptr, ws.g.ptr, ws.l.ptr, ws.u.ptr, ws.boundType.ptr, n);

    LbfgsbResult res;
    res.f = f;
    res.pgNorm = pgNorm;
    res.iter = 0;
    res.evals = evals;
    res.converged = (pgNorm <= cfg.pgtol);

    enum double EPS_MACH = 2.220446049250313e-16;
    double tolF = cfg.factr * EPS_MACH;

    for (int iter = 1; iter <= cfg.maxIter && !res.converged; iter++) {
        int numFree = 0;
        computeCauchyPoint(ws, numFree);
        subspaceMinimize(ws, numFree);

        double dg = dotProd(ws.g.ptr, ws.d.ptr, n);
        if (dg >= 0.0) {
            // Reset Hessian memory to steepest projected descent if direction failed
            ws.curM = 0;
            ws.theta = 1.0;
            computeCauchyPoint(ws, numFree);
            subspaceMinimize(ws, numFree);
            dg = dotProd(ws.g.ptr, ws.d.ptr, n);
            if (dg >= 0.0) {
                break;
            }
        }

        double fNext = f;
        double alpha = 0.0;
        if (!projectedLineSearch(ws, fn, param, f, dg, fNext, alpha, evals)) {
            if (ws.curM > 0) {
                ws.curM = 0;
                ws.theta = 1.0;
                continue;
            }
            break;
        }

        for (int i = 0; i < n; i++) {
            ws.sCur[i] = ws.xNew[i] - ws.x[i];
            ws.yCur[i] = ws.gNew[i] - ws.g[i];
            ws.x[i] = ws.xNew[i];
            ws.g[i] = ws.gNew[i];
        }

        double relDecrease = (f - fNext) / dmax(dabs(f), dmax(dabs(fNext), 1.0));
        f = fNext;
        pgNorm = projGradInfNorm(ws.x.ptr, ws.g.ptr, ws.l.ptr, ws.u.ptr, ws.boundType.ptr, n);
        res.iter = iter;
        res.f = f;
        res.pgNorm = pgNorm;
        res.evals = evals;

        if (pgNorm <= cfg.pgtol || (iter > 2 && relDecrease >= 0.0 && relDecrease <= tolF)) {
            res.converged = true;
            break;
        }

        updateHistory(ws, ws.sCur.ptr, ws.yCur.ptr);
    }

    int active = 0;
    for (int i = 0; i < n; i++) {
        ubyte b = ws.boundType[i];
        if (((b == BOUND_LOWER || b == BOUND_BOTH) && ws.x[i] <= ws.l[i] + 1e-9) ||
            ((b == BOUND_UPPER || b == BOUND_BOTH) && ws.x[i] >= ws.u[i] - 1e-9)) {
            active++;
        }
    }
    res.activeBounds = active;
    return res;
}
