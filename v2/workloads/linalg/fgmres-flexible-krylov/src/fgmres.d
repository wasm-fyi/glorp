module fgmres;

import csr_matrix;
import precond;

@nogc nothrow:

enum uint OUTER_M = 20;

struct FgmresStats {
    uint restarts;
    uint totalIters;
    uint innerSweeps;
    uint innerKrylovSteps;
    double initResNorm;
    double finalResNorm;
    double relRes;
    double maxOrthoDefect;
    bool converged;
}

struct FgmresWorkspace {
    // Dual Z/V Krylov basis arrays (row-major for SIMD128 contiguity)
    double[MAX_N][OUTER_M + 1] V;
    double[MAX_N][OUTER_M] Z;
    double[MAX_N] r;
    double[MAX_N] w;

    double[OUTER_M][OUTER_M + 1] H;
    double[OUTER_M] cs;
    double[OUTER_M] sn;
    double[OUTER_M + 1] g;
    double[OUTER_M] y;

    PrecondWorkspace precondWs;
}

private void applyGivens(double a, double b, double* cOut, double* sOut) {
    double r = sqrt64(a * a + b * b);
    if (r < 1e-30) {
        *cOut = 1.0;
        *sOut = 0.0;
    } else {
        *cOut = a / r;
        *sOut = b / r;
    }
}

/// Solves A * x = b using Flexible GMRES(m) with restarts and variable preconditioner.
/// Returns convergence statistics in `stats`.
void solveFgmres(
    FgmresWorkspace* ws,
    const(CsrMatrix)* A,
    const(double)* b,
    double* x,
    uint restartDim,
    uint maxOuterIters,
    double relTol,
    uint precondMode,
    FgmresStats* stats
) {
    const uint n = A.n;
    const uint m = (restartDim <= OUTER_M) ? restartDim : OUTER_M;

    initPrecondWorkspace(&ws.precondWs, A);
    stats.restarts = 0;
    stats.totalIters = 0;
    stats.maxOrthoDefect = 0.0;
    stats.converged = false;

    double bNorm = norm2Simd(b, n);
    if (bNorm < 1e-30) bNorm = 1.0;

    double rNorm = computeResidual(A, b, x, ws.r.ptr);
    stats.initResNorm = rNorm;
    stats.finalResNorm = rNorm;
    stats.relRes = rNorm / bNorm;

    if (stats.relRes <= relTol) {
        stats.converged = true;
        stats.innerSweeps = ws.precondWs.totalInnerSweeps;
        stats.innerKrylovSteps = ws.precondWs.totalInnerKrylovSteps;
        return;
    }

    while (stats.totalIters < maxOuterIters) {
        stats.restarts++;
        scaleCopySimd(1.0 / rNorm, ws.r.ptr, ws.V[0].ptr, n);

        for (uint i = 0; i <= m; i++) {
            ws.g[i] = 0.0;
            for (uint j = 0; j < m; j++) {
                ws.H[i][j] = 0.0;
            }
        }
        ws.g[0] = rNorm;

        uint jDone = 0;
        for (uint j = 0; j < m && stats.totalIters < maxOuterIters; j++) {
            const uint globalStep = stats.totalIters;
            stats.totalIters++;

            // Apply iteration-varying preconditioner: Z[j] = M_j^{-1} V[j]
            double curRel = fabs64(ws.g[j]) / bNorm;
            applyFlexiblePrecond(
                &ws.precondWs,
                A,
                ws.V[j].ptr,
                ws.Z[j].ptr,
                globalStep,
                curRel,
                precondMode
            );

            // w = A * Z[j]
            spmv(A, ws.Z[j].ptr, ws.w.ptr);

            double wInitNorm = norm2Simd(ws.w.ptr, n);

            // Modified Gram-Schmidt orthogonalization against V[0..j]
            for (uint i = 0; i <= j; i++) {
                double hij = dotSimd(ws.w.ptr, ws.V[i].ptr, n);
                ws.H[i][j] = hij;
                axpySimd(-hij, ws.V[i].ptr, ws.w.ptr, n);
            }

            double hNext = norm2Simd(ws.w.ptr, n);

            // DGKS selective reorthogonalization if cancellation occurred
            if (hNext < 0.5 * wInitNorm) {
                for (uint i = 0; i <= j; i++) {
                    double corr = dotSimd(ws.w.ptr, ws.V[i].ptr, n);
                    ws.H[i][j] += corr;
                    axpySimd(-corr, ws.V[i].ptr, ws.w.ptr, n);
                }
                hNext = norm2Simd(ws.w.ptr, n);
            }

            ws.H[j + 1][j] = hNext;
            if (hNext > 1e-14) {
                scaleCopySimd(1.0 / hNext, ws.w.ptr, ws.V[j + 1].ptr, n);

                // Track worst orthogonality defect against V[0] & V[j]
                double d0 = fabs64(dotSimd(ws.V[j + 1].ptr, ws.V[0].ptr, n));
                double dj = fabs64(dotSimd(ws.V[j + 1].ptr, ws.V[j].ptr, n));
                if (d0 > stats.maxOrthoDefect) stats.maxOrthoDefect = d0;
                if (dj > stats.maxOrthoDefect) stats.maxOrthoDefect = dj;
            }

            // Apply previous Givens rotations to column j of H
            for (uint i = 0; i < j; i++) {
                double t = ws.cs[i] * ws.H[i][j] + ws.sn[i] * ws.H[i + 1][j];
                ws.H[i + 1][j] = -ws.sn[i] * ws.H[i][j] + ws.cs[i] * ws.H[i + 1][j];
                ws.H[i][j] = t;
            }

            // Compute and apply new Givens rotation (j, j+1)
            applyGivens(ws.H[j][j], ws.H[j + 1][j], &ws.cs[j], &ws.sn[j]);
            ws.H[j][j] = ws.cs[j] * ws.H[j][j] + ws.sn[j] * ws.H[j + 1][j];
            ws.H[j + 1][j] = 0.0;

            double gj = ws.g[j];
            ws.g[j] = ws.cs[j] * gj;
            ws.g[j + 1] = -ws.sn[j] * gj;

            jDone = j + 1;
            double estRel = fabs64(ws.g[j + 1]) / bNorm;
            if (estRel <= relTol || hNext <= 1e-14) {
                break;
            }
        }

        // Back-substitution on upper triangular H[0..jDone][0..jDone]
        for (uint ii = jDone; ii > 0; ii--) {
            uint i = ii - 1;
            double sum = ws.g[i];
            for (uint col = i + 1; col < jDone; col++) {
                sum -= ws.H[i][col] * ws.y[col];
            }
            double diag = ws.H[i][i];
            ws.y[i] = (fabs64(diag) > 1e-30) ? (sum / diag) : 0.0;
        }

        // FGMRES solution update uses preconditioned basis Z[0..jDone-1], NOT V!
        for (uint j = 0; j < jDone; j++) {
            axpySimd(ws.y[j], ws.Z[j].ptr, x, n);
        }

        rNorm = computeResidual(A, b, x, ws.r.ptr);
        stats.finalResNorm = rNorm;
        stats.relRes = rNorm / bNorm;

        if (stats.relRes <= relTol) {
            stats.converged = true;
            break;
        }
        if (rNorm < 1e-30) {
            stats.converged = true;
            break;
        }
    }

    stats.innerSweeps = ws.precondWs.totalInnerSweeps;
    stats.innerKrylovSteps = ws.precondWs.totalInnerKrylovSteps;
}
