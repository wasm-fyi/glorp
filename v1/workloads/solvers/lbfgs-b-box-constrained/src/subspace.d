module subspace;

import math_util;
import lbfgsb_types;

@nogc nothrow pure:

// Direct Primal Subspace Minimization on free variables F (Byrd et al. 1995, Section 5).
// Produces feasible search direction ws.d = xBar - ws.x satisfying g^T d < 0.
void subspaceMinimize(LbfgsbWorkspace* ws, int numFree) {
    int n = ws.n;
    int cm = ws.curM;
    int dim = 2 * cm;

    // Default Cauchy direction
    for (int i = 0; i < n; i++) {
        ws.d[i] = ws.xCauchy[i] - ws.x[i];
    }

    if (numFree == 0 || cm == 0) {
        return;
    }

    // Solve K * wVec = cVec for reduced gradient r^c_F = g_F + theta*(xCauchy_F - x_F) - W_F * (M * c)
    if (!solveCompactK(ws, ws.cVec.ptr, ws.wVec.ptr)) {
        return;
    }

    for (int f = 0; f < numFree; f++) {
        int i = ws.freeIdx[f];
        double rVal = ws.g[i] + ws.theta * (ws.xCauchy[i] - ws.x[i]);
        for (int k = 0; k < cm; k++) {
            rVal -= ws.Y[k][i] * ws.wVec[k] + ws.theta * ws.S[k][i] * ws.wVec[cm + k];
        }
        ws.rc[i] = rVal;
    }

    // Compute rhs = W_F^T * r^c_F
    for (int k = 0; k < cm; k++) {
        double yDot = 0.0;
        double sDot = 0.0;
        for (int f = 0; f < numFree; f++) {
            int i = ws.freeIdx[f];
            yDot += ws.Y[k][i] * ws.rc[i];
            sDot += ws.S[k][i] * ws.rc[i];
        }
        ws.rhsVec[k] = yDot;
        ws.rhsVec[cm + k] = ws.theta * sDot;
    }

    // Form A = K - (1/theta) * W_F^T * W_F (size dim x dim)
    double invTheta = 1.0 / ws.theta;
    for (int a = 0; a < dim; a++) {
        for (int b = 0; b < dim; b++) {
            ws.sysMat[a * MAX_2M + b] = ws.Kmat[a * MAX_2M + b];
        }
    }

    for (int f = 0; f < numFree; f++) {
        int i = ws.freeIdx[f];
        double[MAX_2M] wi;
        for (int k = 0; k < cm; k++) {
            wi[k] = ws.Y[k][i];
            wi[cm + k] = ws.theta * ws.S[k][i];
        }
        for (int a = 0; a < dim; a++) {
            double wa = invTheta * wi[a];
            for (int b = 0; b < dim; b++) {
                ws.sysMat[a * MAX_2M + b] -= wa * wi[b];
            }
        }
    }

    if (!solveLinearSystem(ws.sysMat.ptr, MAX_2M, ws.rhsVec.ptr, dim)) {
        return;
    }

    // Unconstrained subspace step: d_u[i] = -invTheta * (rc[i] + invTheta * (W_F * rhsVec)[i])
    double alphaStar = 1.0;
    for (int f = 0; f < numFree; f++) {
        int i = ws.freeIdx[f];
        double wr = 0.0;
        for (int k = 0; k < cm; k++) {
            wr += ws.Y[k][i] * ws.rhsVec[k] + ws.theta * ws.S[k][i] * ws.rhsVec[cm + k];
        }
        double dui = -invTheta * (ws.rc[i] + invTheta * wr);
        ws.du[i] = dui;

        ubyte bt = ws.boundType[i];
        if (dui > 0.0 && (bt == BOUND_BOTH || bt == BOUND_UPPER)) {
            double step = (ws.u[i] - ws.xCauchy[i]) / dui;
            if (step < alphaStar) alphaStar = step;
        } else if (dui < 0.0 && (bt == BOUND_LOWER || bt == BOUND_BOTH)) {
            double step = (ws.l[i] - ws.xCauchy[i]) / dui;
            if (step < alphaStar) alphaStar = step;
        }
    }
    if (alphaStar < 0.0) alphaStar = 0.0;

    // Candidate direction d_cand = (xCauchy + alphaStar * d_u) - x
    double gDotD = 0.0;
    for (int i = 0; i < n; i++) {
        double di = ws.xCauchy[i] - ws.x[i];
        if (!ws.isFixed[i]) {
            bool isFree = false;
            // Check if i was in freeIdx (du initialized only for free vars)
            for (int f = 0; f < numFree; f++) {
                if (ws.freeIdx[f] == i) {
                    isFree = true;
                    break;
                }
            }
            if (isFree) {
                double xiBar = ws.xCauchy[i] + alphaStar * ws.du[i];
                ubyte bt = ws.boundType[i];
                if ((bt == BOUND_LOWER || bt == BOUND_BOTH) && xiBar < ws.l[i]) xiBar = ws.l[i];
                if ((bt == BOUND_UPPER || bt == BOUND_BOTH) && xiBar > ws.u[i]) xiBar = ws.u[i];
                di = xiBar - ws.x[i];
            }
        }
        ws.rc[i] = di; // temp store
        gDotD += ws.g[i] * di;
    }

    // Accept subspace direction if it provides strict descent; otherwise keep Cauchy step
    if (gDotD < 0.0) {
        for (int i = 0; i < n; i++) {
            ws.d[i] = ws.rc[i];
        }
    }
}
