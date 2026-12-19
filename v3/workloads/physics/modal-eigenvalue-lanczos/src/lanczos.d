module lanczos;

import types;
import sparse_solver;

extern (C) {
    double rt_sqrt(double x);
    double rt_fabs(double x);
    double rt_hypot(double a, double b);
    double rt_relaxed_dot_f64(const double* a, const double* b, int n);
    void rt_relaxed_axpy_f64(double* y, const double* x, double alpha, int n);
}

private enum double TWO_PI = 6.28318530717958647692;

/**
 * Implicit QL tridiagonal eigensolver (tql2-style) on symmetric tridiagonal matrix
 * of size m with diagonal d[0..m-1], subdiagonal e[0..m-1] (e[m-1] ignored).
 * Accumulates eigenvectors in Z[0..m-1][0..m-1] (row-major).
 */
private void solveTridiagonalQL(int m, double* d, double* e, double* Z) {
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < m; j++) {
            Z[i * m + j] = (i == j) ? 1.0 : 0.0;
        }
    }
    e[m - 1] = 0.0;

    for (int l = 0; l < m; l++) {
        int iter = 0;
        while (true) {
            int mIdx = l;
            while (mIdx < m - 1) {
                double dd = rt_fabs(d[mIdx]) + rt_fabs(d[mIdx + 1]);
                if (rt_fabs(e[mIdx]) + dd == dd) break;
                mIdx++;
            }
            if (mIdx == l) break;
            if (iter++ >= 40) break;

            double g = (d[l + 1] - d[l]) / (2.0 * e[l]);
            double r = rt_hypot(g, 1.0);
            g = d[mIdx] - d[l] + e[l] / (g + (g >= 0.0 ? r : -r));
            double s = 1.0;
            double c = 1.0;
            double p = 0.0;

            int i;
            for (i = mIdx - 1; i >= l; i--) {
                double f = s * e[i];
                double b = c * e[i];
                r = rt_hypot(f, g);
                e[i + 1] = r;
                if (r == 0.0) {
                    d[i + 1] -= p;
                    e[mIdx] = 0.0;
                    break;
                }
                s = f / r;
                c = g / r;
                g = d[i + 1] - p;
                r = (d[i] - g) * s + 2.0 * c * b;
                p = s * r;
                d[i + 1] = g + p;
                g = c * r - b;

                for (int k = 0; k < m; k++) {
                    double t = Z[k * m + i + 1];
                    Z[k * m + i + 1] = s * Z[k * m + i] + c * t;
                    Z[k * m + i] = c * Z[k * m + i] - s * t;
                }
            }
            if (r == 0.0 && i >= l) continue;
            d[l] -= p;
            e[l] = g;
            e[mIdx] = 0.0;
        }
    }
}

/**
 * Runs Shift-Invert Lanczos generalized eigensolver:
 *   K * phi = lambda * M * phi
 * using operator Op = (K - sigma * M)^-1 * M with full two-pass M-reorthogonalization.
 */
int runShiftInvertLanczos(ref LanczosWorkspace ws, double sigma) {
    int n = ws.numDof;
    int m = (n < KRYLOV_M) ? n : KRYLOV_M;

    factorShiftedSkyline(ws, sigma);

    // Deterministic non-symmetric starting vector q_0
    for (int i = 0; i < n; i++) {
        ws.Q[0][i] = 1.0 + 0.37 * cast(double)((i * 7 + 3) % 13) / 13.0 - 0.15 * cast(double)(i & 3);
    }

    // M-normalize q_0
    csrMatVec(ws.M, &ws.Q[0][0], &ws.Mv[0]);
    double nrm0 = rt_sqrt(rt_fabs(rt_relaxed_dot_f64(&ws.Q[0][0], &ws.Mv[0], n)));
    if (nrm0 < 1e-15) nrm0 = 1.0;
    for (int i = 0; i < n; i++) ws.Q[0][i] /= nrm0;

    int actualM = m;
    for (int j = 0; j < m; j++) {
        // w = (K - sigma * M)^-1 * (M * q_j)
        csrMatVec(ws.M, &ws.Q[j][0], &ws.w[0]);
        solveShiftedSkyline(ws.A, &ws.w[0]);

        if (j > 0) {
            rt_relaxed_axpy_f64(&ws.w[0], &ws.Q[j - 1][0], -ws.beta[j - 1], n);
        }

        // alpha_j = q_j^T * M * w
        csrMatVec(ws.M, &ws.w[0], &ws.Mv[0]);
        double aj = rt_relaxed_dot_f64(&ws.Q[j][0], &ws.Mv[0], n);
        ws.alpha[j] = aj;
        rt_relaxed_axpy_f64(&ws.w[0], &ws.Q[j][0], -aj, n);

        // Two-pass full M-reorthogonalization against Q[0..j]
        for (int pass = 0; pass < 2; pass++) {
            csrMatVec(ws.M, &ws.w[0], &ws.Mv[0]);
            for (int k = 0; k <= j; k++) {
                double coeff = rt_relaxed_dot_f64(&ws.Q[k][0], &ws.Mv[0], n);
                rt_relaxed_axpy_f64(&ws.w[0], &ws.Q[k][0], -coeff, n);
            }
        }

        csrMatVec(ws.M, &ws.w[0], &ws.Mv[0]);
        double bj = rt_sqrt(rt_fabs(rt_relaxed_dot_f64(&ws.w[0], &ws.Mv[0], n)));
        ws.beta[j] = bj;

        if (bj < 1e-12) {
            actualM = j + 1;
            break;
        }
        if (j + 1 < m) {
            double invB = 1.0 / bj;
            for (int i = 0; i < n; i++) ws.Q[j + 1][i] = ws.w[i] * invB;
        }
    }

    for (int i = 0; i < actualM; i++) {
        ws.triDiag[i] = ws.alpha[i];
        ws.triSub[i] = ws.beta[i];
    }

    solveTridiagonalQL(actualM, &ws.triDiag[0], &ws.triSub[0], &ws.ritzVecs[0]);

    // Convert Ritz eigenvalues theta -> lambda = sigma + 1 / theta, sort ascending by positive lambda
    int[KRYLOV_M] order;
    double[KRYLOV_M] lambdas;
    for (int k = 0; k < actualM; k++) {
        order[k] = k;
        double th = ws.triDiag[k];
        lambdas[k] = (rt_fabs(th) > 1e-14) ? (sigma + 1.0 / th) : 1e18;
        if (lambdas[k] <= 0.0) lambdas[k] = 1e18;
    }

    for (int i = 0; i < actualM - 1; i++) {
        for (int j = i + 1; j < actualM; j++) {
            if (lambdas[order[j]] < lambdas[order[i]]) {
                int tmp = order[i];
                order[i] = order[j];
                order[j] = tmp;
            }
        }
    }

    int outModes = (actualM < NUM_MODES) ? actualM : NUM_MODES;
    for (int mode = 0; mode < outModes; mode++) {
        int rIdx = order[mode];
        double lam = lambdas[rIdx];
        ws.eigvals[mode] = lam;
        ws.freqsHz[mode] = rt_sqrt(lam) / TWO_PI;

        // Reconstruct mode shape phi = sum_{k=0..actualM-1} Z[k, rIdx] * Q[k]
        for (int i = 0; i < n; i++) ws.modes[mode][i] = 0.0;
        for (int k = 0; k < actualM; k++) {
            double c = ws.ritzVecs[k * actualM + rIdx];
            rt_relaxed_axpy_f64(&ws.modes[mode][0], &ws.Q[k][0], c, n);
        }

        // Compute generalized residual ||K*phi - lam*M*phi||_2 / ||K*phi||_2
        csrMatVec(ws.K, &ws.modes[mode][0], &ws.Kv[0]);
        csrMatVec(ws.M, &ws.modes[mode][0], &ws.Mv[0]);
        double kNormSq = rt_relaxed_dot_f64(&ws.Kv[0], &ws.Kv[0], n);
        rt_relaxed_axpy_f64(&ws.Kv[0], &ws.Mv[0], -lam, n);
        double rNormSq = rt_relaxed_dot_f64(&ws.Kv[0], &ws.Kv[0], n);
        ws.residuals[mode] = (kNormSq > 1e-24) ? rt_sqrt(rNormSq / kNormSq) : 0.0;
    }

    return outModes;
}
