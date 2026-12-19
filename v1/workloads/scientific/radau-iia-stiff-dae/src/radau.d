module radau;

import linalg;
import math_det;
import problems;

@nogc nothrow:

struct RadauResult {
    double[MAX_N] y;
    int acceptedSteps;
    int rejectedSteps;
    int newtonIters;
    int jacEvals;
    int luDecomps;
    int rhsEvals;
    bool converged;
}

// Precomputed 3-stage Radau IIA Butcher tableau & Hairer-Wanner error constants
struct RadauTableau {
    double[3] c;
    double[3][3] A;
    double[3][3] Ainv;
    double gamma;
    double[3] e;
}

RadauTableau buildRadauTableau() @safe {
    double s6 = detSqrt(6.0);
    RadauTableau tab;
    tab.c[0] = (4.0 - s6) / 10.0;
    tab.c[1] = (4.0 + s6) / 10.0;
    tab.c[2] = 1.0;

    tab.A[0][0] = (88.0 - 7.0 * s6) / 360.0;
    tab.A[0][1] = (296.0 - 169.0 * s6) / 1800.0;
    tab.A[0][2] = (-2.0 + 3.0 * s6) / 225.0;

    tab.A[1][0] = (296.0 + 169.0 * s6) / 1800.0;
    tab.A[1][1] = (88.0 + 7.0 * s6) / 360.0;
    tab.A[1][2] = (-2.0 - 3.0 * s6) / 225.0;

    tab.A[2][0] = (16.0 - s6) / 36.0;
    tab.A[2][1] = (16.0 + s6) / 36.0;
    tab.A[2][2] = 1.0 / 9.0;

    // Exact inverse of Radau IIA Butcher matrix A
    tab.Ainv[0][0] = (324.0 + 23.0 * s6) / 120.0; // wait: compute exact 3x3 inverse directly!
    // Compute exact 3x3 inverse of tab.A
    double a00 = tab.A[0][0], a01 = tab.A[0][1], a02 = tab.A[0][2];
    double a10 = tab.A[1][0], a11 = tab.A[1][1], a12 = tab.A[1][2];
    double a20 = tab.A[2][0], a21 = tab.A[2][1], a22 = tab.A[2][2];
    double det = a00 * (a11 * a22 - a12 * a21)
               - a01 * (a10 * a22 - a12 * a20)
               + a02 * (a10 * a21 - a11 * a20);
    double invDet = 1.0 / det;
    tab.Ainv[0][0] = (a11 * a22 - a12 * a21) * invDet;
    tab.Ainv[0][1] = (a02 * a21 - a01 * a22) * invDet;
    tab.Ainv[0][2] = (a01 * a12 - a02 * a11) * invDet;
    tab.Ainv[1][0] = (a12 * a20 - a10 * a22) * invDet;
    tab.Ainv[1][1] = (a00 * a22 - a02 * a20) * invDet;
    tab.Ainv[1][2] = (a02 * a10 - a00 * a12) * invDet;
    tab.Ainv[2][0] = (a10 * a21 - a11 * a20) * invDet;
    tab.Ainv[2][1] = (a01 * a20 - a00 * a21) * invDet;
    tab.Ainv[2][2] = (a00 * a11 - a01 * a10) * invDet;

    // Hairer-Wanner real eigenvalue gamma of A and embedded 4th-order error weights
    tab.gamma = 0.27488882959567734;
    tab.e[0] = tab.gamma * (-13.0 - 7.0 * s6) / 3.0;
    tab.e[1] = tab.gamma * (-13.0 + 7.0 * s6) / 3.0;
    tab.e[2] = tab.gamma * (-1.0 / 3.0);
    return tab;
}

RadauResult solveRadauIIA(const(StiffProblem)* p) @trusted {
    RadauTableau tab = buildRadauTableau();
    RadauResult res;
    int n = p.n;
    int n3 = 3 * n;

    double[MAX_N] y;
    double[MAX_N] f0;
    double[MAX_N] scale;
    double[MAX_N * MAX_N] J;
    double[MAX_N * MAX_N] luErr;
    int[MAX_N] ipivErr;
    double[MAX_3N * MAX_3N] W3;
    int[MAX_3N] ipiv3;

    double[MAX_3N] Z;
    double[MAX_3N] dZ;
    double[MAX_N] stageY;
    double[MAX_N][3] stageF;
    double[MAX_N] errVec;

    for (int i = 0; i < n; i++) {
        y[i] = p.y0[i];
    }

    double t = p.t0;
    double h = p.hInit;
    double hOld = h;
    double errOld = 1.0;
    bool jacValid = false;
    bool luValid = false;
    double theta = 1.0;

    evalRhs(p, t, y.ptr, f0.ptr);
    res.rhsEvals++;

    enum int MAX_STEPS = 4000;
    for (int step = 0; step < MAX_STEPS; step++) {
        if (t >= p.tEnd - 1e-14 * detMax(1.0, p.tEnd)) {
            res.converged = true;
            break;
        }
        if (t + h > p.tEnd) {
            h = p.tEnd - t;
        }

        for (int i = 0; i < n; i++) {
            scale[i] = p.atol + p.rtol * detFabs(y[i]);
        }

        if (!jacValid) {
            evalJacobian(p, t, y.ptr, J.ptr);
            res.jacEvals++;
            jacValid = true;
            luValid = false;
        }

        if (!luValid || detFabs(h - hOld) / hOld > 0.2) {
            // Assemble 3n x 3n simplified Newton matrix:
            // W3[(si*n + i), (sj*n + j)] = delta_{si,sj} * M_{ij} - h * A_{si,sj} * J_{ij}
            // Wait: in Z = Y - y_n formulation, M * Z_i = h * sum_j A_{ij} f(t + c_j h, y_n + Z_j)
            // Alternatively, in transformed A^-1 formulation: (A^-1 x M - h I x J) dZ = ...
            // Direct W3 = I_3 x M - h A x J matches data_structure "3n x 3n simplified Newton Jacobian and LU stage solver"!
            for (int si = 0; si < 3; si++) {
                for (int sj = 0; sj < 3; sj++) {
                    double hA = h * tab.A[si][sj];
                    for (int i = 0; i < n; i++) {
                        int row = si * n + i;
                        for (int j = 0; j < n; j++) {
                            int col = sj * n + j;
                            double val = -hA * J[i * n + j];
                            if (si == sj && i == j) {
                                val += p.massDiag[i];
                            }
                            W3[row * MAX_3N + col] = val;
                        }
                    }
                }
            }
            if (!luDecomp(n3, MAX_3N, W3.ptr, ipiv3.ptr)) {
                h *= 0.5;
                luValid = false;
                continue;
            }

            // Assemble n x n error filter matrix: M - h * gamma * J
            for (int i = 0; i < n; i++) {
                for (int j = 0; j < n; j++) {
                    double val = -h * tab.gamma * J[i * n + j];
                    if (i == j) val += p.massDiag[i];
                    luErr[i * MAX_N + j] = val;
                }
            }
            if (!luDecomp(n, MAX_N, luErr.ptr, ipivErr.ptr)) {
                h *= 0.5;
                luValid = false;
                continue;
            }
            res.luDecomps++;
            hOld = h;
            luValid = true;
        }

        // Initial guess Z_i = 0 (or zero-order extrapolation)
        for (int k = 0; k < n3; k++) {
            Z[k] = 0.0;
        }

        // Simplified Newton iteration on 3n x 3n system:
        // R_i = -M * Z_i + h * sum_{j=0}^2 A_{ij} * f(t + c_j h, y + Z_j)
        bool newtonOk = false;
        double dNormPrev = 1.0;
        double fNewtTol = detMax(10.0 * 2.22e-16 / p.rtol, detMin(0.03, detSqrt(p.rtol)));

        for (int nit = 0; nit < 7; nit++) {
            res.newtonIters++;
            for (int sj = 0; sj < 3; sj++) {
                for (int i = 0; i < n; i++) {
                    stageY[i] = y[i] + Z[sj * n + i];
                }
                evalRhs(p, t + tab.c[sj] * h, stageY.ptr, stageF[sj].ptr);
                res.rhsEvals++;
            }

            for (int si = 0; si < 3; si++) {
                for (int i = 0; i < n; i++) {
                    double sumF = 0.0;
                    for (int sj = 0; sj < 3; sj++) {
                        sumF += tab.A[si][sj] * stageF[sj][i];
                    }
                    dZ[si * n + i] = -p.massDiag[i] * Z[si * n + i] + h * sumF;
                }
            }

            luSolve(n3, MAX_3N, W3.ptr, ipiv3.ptr, dZ.ptr);

            double dNormSq = 0.0;
            for (int k = 0; k < n3; k++) {
                Z[k] += dZ[k];
                double r = dZ[k] / scale[k % n];
                dNormSq += r * r;
            }
            double dNorm = detSqrt(dNormSq / cast(double)n3);

            if (nit > 0) {
                theta = dNorm / detMax(dNormPrev, 1e-16);
                if (theta >= 0.99) {
                    break;
                }
                double eta = theta / (1.0 - theta);
                if (eta * dNorm < fNewtTol) {
                    newtonOk = true;
                    break;
                }
            } else if (dNorm < 1e-12) {
                newtonOk = true;
                break;
            }
            dNormPrev = dNorm;
        }

        if (!newtonOk) {
            res.rejectedSteps++;
            h *= 0.5;
            if (h < 1e-14) break;
            jacValid = false;
            luValid = false;
            continue;
        }

        // Hairer-Wanner embedded 4th-order error estimation:
        // (M - h * gamma * J) * errVec = h * gamma * f0 + M * (e0*Z0 + e1*Z1 + e2*Z2)
        for (int i = 0; i < n; i++) {
            double mz = tab.e[0] * Z[0 * n + i] + tab.e[1] * Z[1 * n + i] + tab.e[2] * Z[2 * n + i];
            errVec[i] = h * tab.gamma * f0[i] + p.massDiag[i] * mz;
        }
        luSolve(n, MAX_N, luErr.ptr, ipivErr.ptr, errVec.ptr);
        double errNorm = weightedRmsNorm(n, errVec.ptr, scale.ptr);

        // If rejected on first try with frozen Jacobian, recompute err using fresh stage evaluation
        if (errNorm > 1.0) {
            res.rejectedSteps++;
            double fac = 0.9 * detPow(errNorm, -0.25);
            if (fac < 0.2) fac = 0.2;
            h *= fac;
            if (h < 1e-14) break;
            if (theta > 1e-2) {
                jacValid = false;
            }
            continue;
        }

        // Step accepted! Stiffly accurate Radau IIA update: y_{n+1} = y_n + Z_3
        t += h;
        for (int i = 0; i < n; i++) {
            y[i] += Z[2 * n + i];
        }
        res.acceptedSteps++;

        evalRhs(p, t, y.ptr, f0.ptr);
        res.rhsEvals++;

        // Gustafsson / PI adaptive step-size controller
        double errSafe = detMax(errNorm, 1e-6);
        double fac = 0.9 * detPow(errSafe, -0.25) * detPow(errOld / errSafe, 0.08);
        if (fac > 4.0) fac = 4.0;
        if (fac < 0.2) fac = 0.2;
        errOld = errSafe;

        double hNew = h * fac;
        if (hNew > (p.tEnd - p.t0) * 0.25) hNew = (p.tEnd - p.t0) * 0.25;
        // Reuse Jacobian if Newton converged rapidly (theta < 1e-3)
        if (theta > 1e-3) {
            jacValid = false;
        }
        h = hNew;
    }

    for (int i = 0; i < n; i++) {
        res.y[i] = y[i];
    }
    return res;
}
