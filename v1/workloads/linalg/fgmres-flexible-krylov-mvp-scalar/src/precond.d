module precond;

import csr_matrix;

@nogc nothrow:

enum uint INNER_M = 5;

struct PrecondWorkspace {
    double[MAX_N] diagInv;
    double[MAX_N] rInner;
    double[MAX_N] wInner;
    // Row-major [vecIdx][elemIdx] so each Krylov basis vector is contiguous for SIMD128!
    double[MAX_N][INNER_M + 1] vInner;
    double[MAX_N][INNER_M] zInner;
    double[INNER_M][INNER_M + 1] hInner;
    double[INNER_M] csInner;
    double[INNER_M] snInner;
    double[INNER_M + 1] gInner;
    double[INNER_M] yInner;
    uint totalInnerSweeps;
    uint totalInnerKrylovSteps;
}

void initPrecondWorkspace(PrecondWorkspace* ws, const(CsrMatrix)* A) {
    ws.totalInnerSweeps = 0;
    ws.totalInnerKrylovSteps = 0;
    const uint n = A.n;
    for (uint i = 0; i < n; i++) {
        double d = A.values[A.diagIdx[i]];
        ws.diagInv[i] = (fabs64(d) > 1e-14) ? (1.0 / d) : 1.0;
    }
}

/// Performs symmetric SOR (SSOR) sweeps on A * z = rhs starting from z = 0,
/// using a step-dependent relaxation parameter `omega` and stopping early if
/// the inner residual drops below `innerRelTol`.
void applyVariableSsor(
    PrecondWorkspace* ws,
    const(CsrMatrix)* A,
    const(double)* rhs,
    double* z,
    uint maxSweeps,
    double omega,
    double innerRelTol
) {
    const uint n = A.n;
    zeroVec(z, n);

    double rhsNorm = norm2Simd(rhs, n);
    if (rhsNorm < 1e-30) return;

    for (uint sweep = 0; sweep < maxSweeps; sweep++) {
        ws.totalInnerSweeps++;

        // Forward Gauss-Seidel / SOR sweep
        for (uint i = 0; i < n; i++) {
            const uint start = A.rowPtr[i];
            const uint end = A.rowPtr[i + 1];
            const uint dIdx = A.diagIdx[i];
            double sum = 0.0;
            for (uint k = start; k < end; k++) {
                if (k != dIdx) {
                    sum += A.values[k] * z[A.colIdx[k]];
                }
            }
            double gs = (rhs[i] - sum) * ws.diagInv[i];
            z[i] = (1.0 - omega) * z[i] + omega * gs;
        }

        // Backward SOR sweep
        for (uint ii = n; ii > 0; ii--) {
            const uint i = ii - 1;
            const uint start = A.rowPtr[i];
            const uint end = A.rowPtr[i + 1];
            const uint dIdx = A.diagIdx[i];
            double sum = 0.0;
            for (uint k = start; k < end; k++) {
                if (k != dIdx) {
                    sum += A.values[k] * z[A.colIdx[k]];
                }
            }
            double gs = (rhs[i] - sum) * ws.diagInv[i];
            z[i] = (1.0 - omega) * z[i] + omega * gs;
        }

        if (sweep + 1 < maxSweeps && innerRelTol > 0.0) {
            double rNorm = computeResidual(A, rhs, z, ws.rInner.ptr);
            if (rNorm <= innerRelTol * rhsNorm) {
                break;
            }
        }
    }
}

/// Nonlinear / iteration-varying variable preconditioner for FGMRES:
/// Mode 0: Adaptive multi-sweep Variable-Omega SSOR.
/// Mode 1: Inner Flexible GMRES(k_in) preconditioned by variable-omega SSOR,
///         whose inner Krylov dimension and damping vary with outerStep and relRes.
void applyFlexiblePrecond(
    PrecondWorkspace* ws,
    const(CsrMatrix)* A,
    const(double)* vIn,
    double* zOut,
    uint outerStep,
    double relRes,
    uint mode
) {
    const uint n = A.n;
    static immutable double[6] OMEGA_SCHEDULE = [1.15, 1.32, 1.48, 1.24, 1.52, 1.10];
    double omega = OMEGA_SCHEDULE[outerStep % 6];

    if (mode == 0) {
        uint sweeps = 2 + (outerStep % 4);
        if (relRes < 1e-3) sweeps += 2;
        applyVariableSsor(ws, A, vIn, zOut, sweeps, omega, 0.15);
        return;
    }

    // Mode 1: Inner Flexible-GMRES(k_in) with 1-2 sweeps of variable-omega SSOR
    uint innerK = (outerStep & 1) == 0 ? 4 : 5;
    if (innerK > INNER_M) innerK = INNER_M;

    zeroVec(zOut, n);
    double r0Norm = norm2Simd(vIn, n);
    if (r0Norm < 1e-30) return;

    scaleCopySimd(1.0 / r0Norm, vIn, ws.vInner[0].ptr, n);

    for (uint i = 0; i <= innerK; i++) {
        ws.gInner[i] = 0.0;
        for (uint j = 0; j < innerK; j++) {
            ws.hInner[i][j] = 0.0;
        }
    }
    ws.gInner[0] = r0Norm;

    uint kDone = 0;
    for (uint j = 0; j < innerK; j++) {
        ws.totalInnerKrylovSteps++;

        double stepOmega = omega - 0.05 * cast(double)(j & 1);
        uint sweeps = (j == 0 && relRes < 1e-2) ? 2 : 1;
        applyVariableSsor(ws, A, ws.vInner[j].ptr, ws.zInner[j].ptr, sweeps, stepOmega, 0.0);

        spmv(A, ws.zInner[j].ptr, ws.wInner.ptr);

        // Modified Gram-Schmidt orthogonalization against vInner[0..j]
        for (uint i = 0; i <= j; i++) {
            double hij = dotSimd(ws.wInner.ptr, ws.vInner[i].ptr, n);
            ws.hInner[i][j] = hij;
            axpySimd(-hij, ws.vInner[i].ptr, ws.wInner.ptr, n);
        }

        double hNext = norm2Simd(ws.wInner.ptr, n);
        ws.hInner[j + 1][j] = hNext;

        if (hNext > 1e-14) {
            scaleCopySimd(1.0 / hNext, ws.wInner.ptr, ws.vInner[j + 1].ptr, n);
        }

        // Apply prior Givens rotations to column j of H
        for (uint i = 0; i < j; i++) {
            double t = ws.csInner[i] * ws.hInner[i][j] + ws.snInner[i] * ws.hInner[i + 1][j];
            ws.hInner[i + 1][j] = -ws.snInner[i] * ws.hInner[i][j] + ws.csInner[i] * ws.hInner[i + 1][j];
            ws.hInner[i][j] = t;
        }

        double a = ws.hInner[j][j];
        double b = ws.hInner[j + 1][j];
        double denom = sqrt64(a * a + b * b);
        if (denom < 1e-30) {
            ws.csInner[j] = 1.0;
            ws.snInner[j] = 0.0;
        } else {
            ws.csInner[j] = a / denom;
            ws.snInner[j] = b / denom;
        }

        ws.hInner[j][j] = ws.csInner[j] * a + ws.snInner[j] * b;
        ws.hInner[j + 1][j] = 0.0;

        double gj = ws.gInner[j];
        ws.gInner[j] = ws.csInner[j] * gj;
        ws.gInner[j + 1] = -ws.snInner[j] * gj;

        kDone = j + 1;
        if (fabs64(ws.gInner[j + 1]) <= 0.10 * r0Norm || hNext <= 1e-14) {
            break;
        }
    }

    // Back-substitution on upper triangular H[0..kDone][0..kDone]
    for (uint ii = kDone; ii > 0; ii--) {
        uint i = ii - 1;
        double sum = ws.gInner[i];
        for (uint col = i + 1; col < kDone; col++) {
            sum -= ws.hInner[i][col] * ws.yInner[col];
        }
        double diag = ws.hInner[i][i];
        ws.yInner[i] = (fabs64(diag) > 1e-30) ? (sum / diag) : 0.0;
    }

    // Form preconditioned output zOut = sum_{j=0..kDone-1} y_j * zInner[j]
    for (uint j = 0; j < kDone; j++) {
        axpySimd(ws.yInner[j], ws.zInner[j].ptr, zOut, n);
    }
}
