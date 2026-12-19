module cauchy;

import math_util;
import lbfgsb_types;

@nogc nothrow pure:

private void sortBreakpoints(int* idx, const double* t, int count) {
    // Insertion + Shell sort for deterministic zero-allocation breakpoint ordering
    int gap = count / 2;
    while (gap > 0) {
        for (int i = gap; i < count; i++) {
            int tmp = idx[i];
            double tv = t[tmp];
            int j = i;
            while (j >= gap && t[idx[j - gap]] > tv) {
                idx[j] = idx[j - gap];
                j -= gap;
            }
            idx[j] = tmp;
        }
        gap /= 2;
    }
}

// Generalized Cauchy Point (Algorithm CP from Byrd, Lu, Nocedal, Zhu 1995).
// Populates ws.xCauchy, ws.cVec (= W^T (xCauchy - x)), and ws.freeIdx / numFree.
void computeCauchyPoint(LbfgsbWorkspace* ws, ref int numFree) {
    int n = ws.n;
    int cm = ws.curM;
    int dim = 2 * cm;

    int nBreak = 0;
    for (int i = 0; i < n; i++) {
        ws.xCauchy[i] = ws.x[i];
        ws.isFixed[i] = false;
        double gi = ws.g[i];
        ubyte bt = ws.boundType[i];
        double ti = 1e300;
        if (gi < 0.0 && (bt == BOUND_BOTH || bt == BOUND_UPPER)) {
            ti = (ws.x[i] - ws.u[i]) / gi;
        } else if (gi > 0.0 && (bt == BOUND_LOWER || bt == BOUND_BOTH)) {
            ti = (ws.x[i] - ws.l[i]) / gi;
        }
        if (ti < 0.0) ti = 0.0;

        if (ti == 0.0 || gi == 0.0) {
            ws.d[i] = 0.0;
            ws.isFixed[i] = (ti == 0.0 && gi != 0.0);
        } else {
            ws.d[i] = -gi;
            ws.bpTime[i] = ti;
            if (ti < 1e299) {
                ws.bpIdx[nBreak] = i;
                nBreak++;
            }
        }
    }

    sortBreakpoints(ws.bpIdx.ptr, ws.bpTime.ptr, nBreak);

    // Initialize p = W^T d, c = 0, f' = -d^T d, f'' = -theta * f' - p^T M p
    for (int k = 0; k < dim; k++) {
        ws.cVec[k] = 0.0;
        ws.pVec[k] = 0.0;
    }
    if (cm > 0) {
        computeWtVec(ws, ws.d.ptr, ws.pVec.ptr);
    }

    double fp = -norm2Sq(ws.d.ptr, n);
    double fpp = -ws.theta * fp;
    if (cm > 0) {
        if (solveCompactK(ws, ws.pVec.ptr, ws.wVec.ptr)) {
            fpp -= dotProd(ws.pVec.ptr, ws.wVec.ptr, dim);
        }
    }
    if (fpp < 1e-16) fpp = 1e-16;

    double dtMin = -fp / fpp;
    double tOld = 0.0;
    int bIdx = 0;

    while (bIdx < nBreak) {
        double tNew = ws.bpTime[ws.bpIdx[bIdx]];
        double dt = tNew - tOld;
        if (dtMin < dt || fp >= 0.0) {
            break;
        }

        // Advance c along full segment [tOld, tNew]
        for (int k = 0; k < dim; k++) {
            ws.cVec[k] += dt * ws.pVec[k];
        }

        // Process all breakpoints sharing tNew
        while (bIdx < nBreak && ws.bpTime[ws.bpIdx[bIdx]] <= tNew + 1e-15) {
            int varI = ws.bpIdx[bIdx];
            bIdx++;
            double zb = ws.d[varI];
            double gi = ws.g[varI];

            // Fix xCauchy[varI] exactly to its hit bound
            if (zb > 0.0) {
                ws.xCauchy[varI] = ws.u[varI];
            } else {
                ws.xCauchy[varI] = ws.l[varI];
            }
            ws.isFixed[varI] = true;
            ws.d[varI] = 0.0;

            double dz = ws.xCauchy[varI] - ws.x[varI];
            fp += dt * fpp + gi * gi + ws.theta * gi * dz;
            fpp -= ws.theta * gi * gi;

            if (cm > 0) {
                // w_b = row varI of W: [Y[k][varI], theta * S[k][varI]]
                double[MAX_2M] wb;
                for (int k = 0; k < cm; k++) {
                    wb[k] = ws.Y[k][varI];
                    wb[cm + k] = ws.theta * ws.S[k][varI];
                }
                if (solveCompactK(ws, wb.ptr, ws.wVec.ptr)) {
                    double wc = dotProd(ws.cVec.ptr, ws.wVec.ptr, dim);
                    double wp = dotProd(ws.pVec.ptr, ws.wVec.ptr, dim);
                    double ww = dotProd(wb.ptr, ws.wVec.ptr, dim);
                    fp -= gi * wc;
                    fpp -= 2.0 * gi * wp + gi * gi * ww;
                }
                for (int k = 0; k < dim; k++) {
                    ws.pVec[k] += gi * wb[k];
                }
            }
            dt = 0.0; // only advance dt once per distinct breakpoint time
        }

        if (fpp < 1e-16) fpp = 1e-16;
        tOld = tNew;
        dtMin = fp < 0.0 ? (-fp / fpp) : 0.0;
    }

    double dtFinal = dtMin > 0.0 ? dtMin : 0.0;
    if (fp >= 0.0) dtFinal = 0.0;
    double tFinal = tOld + dtFinal;

    for (int k = 0; k < dim; k++) {
        ws.cVec[k] += dtFinal * ws.pVec[k];
    }

    numFree = 0;
    for (int i = 0; i < n; i++) {
        if (!ws.isFixed[i]) {
            double xi = ws.x[i] + tFinal * ws.d[i];
            ubyte bt = ws.boundType[i];
            if ((bt == BOUND_LOWER || bt == BOUND_BOTH) && xi < ws.l[i]) xi = ws.l[i];
            if ((bt == BOUND_UPPER || bt == BOUND_BOTH) && xi > ws.u[i]) xi = ws.u[i];
            ws.xCauchy[i] = xi;

            bool atBound = ((bt == BOUND_LOWER || bt == BOUND_BOTH) && xi <= ws.l[i] + 1e-15) ||
                           ((bt == BOUND_UPPER || bt == BOUND_BOTH) && xi >= ws.u[i] - 1e-15);
            if (!atBound) {
                ws.freeIdx[numFree] = i;
                numFree++;
            }
        }
    }
}
