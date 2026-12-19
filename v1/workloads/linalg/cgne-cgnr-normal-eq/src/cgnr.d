module cgnr;

import math_det;
import sparse_rect;

@nogc nothrow:

struct NormalEqWorkspace {
    SparseRectCSR mat;
    double[MAX_ROWS] b;
    double[MAX_ROWS] r;
    double[MAX_ROWS] w;
    double[MAX_COLS] x;
    double[MAX_COLS] x_true;
    double[MAX_COLS] z;
    double[MAX_COLS] p;
    double[MAX_COLS] z_pre;
    double[MAX_COLS] col_diag;
}

struct SolverStats {
    uint iters;
    double residual_norm;
    double normal_rel_res;
    bool converged;
}

// CGNR: Conjugate Gradient on the Normal Equations (A^T A x = A^T b)
// Solves min ||A x - b||_2 without explicitly forming A^T A.
// Supports optional diagonal Jacobi preconditioning on A^T A.
SolverStats solveCGNR(ref NormalEqWorkspace ws, bool precond, uint maxIters, double tol) @trusted {
    SolverStats stats;
    const uint m = ws.mat.m;
    const uint n = ws.mat.n;

    if (precond) {
        computeColNormSq(ws.mat, &ws.col_diag[0]);
    } else {
        for (uint j = 0; j < n; j++) ws.col_diag[j] = 1.0;
    }

    for (uint j = 0; j < n; j++) ws.x[j] = 0.0;

    // r = b - A * x  (initially x = 0 -> r = b)
    for (uint i = 0; i < m; i++) ws.r[i] = ws.b[i];

    // z = A^T * r
    matvecAT(ws.mat, &ws.r[0], &ws.z[0]);
    const double z0_norm = vecNorm2(n, &ws.z[0]);
    const double z0_safe = z0_norm > 1e-30 ? z0_norm : 1.0;

    for (uint j = 0; j < n; j++) {
        ws.z_pre[j] = ws.z[j] / ws.col_diag[j];
        ws.p[j] = ws.z_pre[j];
    }

    double rz_old = vecDot(n, &ws.z[0], &ws.z_pre[0]);
    stats.iters = 0;
    stats.normal_rel_res = 1.0;
    stats.residual_norm = vecNorm2(m, &ws.r[0]);
    stats.converged = false;

    if (z0_norm <= tol) {
        stats.normal_rel_res = 0.0;
        stats.converged = true;
        return stats;
    }

    for (uint iter = 1; iter <= maxIters; iter++) {
        // w = A * p
        matvecA(ws.mat, &ws.p[0], &ws.w[0]);
        const double ww = vecDot(m, &ws.w[0], &ws.w[0]);
        if (ww < 1e-35) break;

        const double alpha = rz_old / ww;
        for (uint j = 0; j < n; j++) {
            ws.x[j] += alpha * ws.p[j];
        }
        for (uint i = 0; i < m; i++) {
            ws.r[i] -= alpha * ws.w[i];
        }

        // z = A^T * r
        matvecAT(ws.mat, &ws.r[0], &ws.z[0]);
        const double z_norm = vecNorm2(n, &ws.z[0]);
        stats.iters = iter;
        stats.normal_rel_res = z_norm / z0_safe;

        if (stats.normal_rel_res <= tol) {
            // Recompute exact residual r = b - A * x to eliminate drift
            matvecA(ws.mat, &ws.x[0], &ws.w[0]);
            for (uint i = 0; i < m; i++) ws.r[i] = ws.b[i] - ws.w[i];
            matvecAT(ws.mat, &ws.r[0], &ws.z[0]);
            stats.residual_norm = vecNorm2(m, &ws.r[0]);
            stats.normal_rel_res = vecNorm2(n, &ws.z[0]) / z0_safe;
            stats.converged = (stats.normal_rel_res <= tol * 10.0);
            if (stats.converged) return stats;
        }

        for (uint j = 0; j < n; j++) {
            ws.z_pre[j] = ws.z[j] / ws.col_diag[j];
        }
        const double rz_new = vecDot(n, &ws.z[0], &ws.z_pre[0]);
        const double beta = rz_new / rz_old;
        for (uint j = 0; j < n; j++) {
            ws.p[j] = ws.z_pre[j] + beta * ws.p[j];
        }
        rz_old = rz_new;
    }

    stats.residual_norm = vecNorm2(m, &ws.r[0]);
    return stats;
}

// CGNE (Craig's Method): Conjugate Gradient on A A^T y = b, x = A^T y
// Computes the minimum Euclidean-norm solution of consistent underdetermined A x = b.
SolverStats solveCGNE(ref NormalEqWorkspace ws, uint maxIters, double tol) @trusted {
    SolverStats stats;
    const uint m = ws.mat.m;
    const uint n = ws.mat.n;

    for (uint j = 0; j < n; j++) ws.x[j] = 0.0;
    for (uint i = 0; i < m; i++) ws.r[i] = ws.b[i];

    const double b_norm = vecNorm2(m, &ws.r[0]);
    const double b_safe = b_norm > 1e-30 ? b_norm : 1.0;

    // p_0 = A^T * r_0
    matvecAT(ws.mat, &ws.r[0], &ws.p[0]);
    double rr_old = vecDot(m, &ws.r[0], &ws.r[0]);

    stats.iters = 0;
    stats.residual_norm = b_norm;
    stats.normal_rel_res = 1.0;
    stats.converged = false;

    for (uint iter = 1; iter <= maxIters; iter++) {
        const double pp = vecDot(n, &ws.p[0], &ws.p[0]);
        if (pp < 1e-35) break;

        const double alpha = rr_old / pp;
        for (uint j = 0; j < n; j++) {
            ws.x[j] += alpha * ws.p[j];
        }

        // w = A * p
        matvecA(ws.mat, &ws.p[0], &ws.w[0]);
        for (uint i = 0; i < m; i++) {
            ws.r[i] -= alpha * ws.w[i];
        }

        const double rr_new = vecDot(m, &ws.r[0], &ws.r[0]);
        const double r_norm = detSqrt(rr_new);
        stats.iters = iter;
        stats.residual_norm = r_norm;
        stats.normal_rel_res = r_norm / b_safe;

        if (stats.normal_rel_res <= tol) {
            matvecA(ws.mat, &ws.x[0], &ws.w[0]);
            for (uint i = 0; i < m; i++) ws.r[i] = ws.b[i] - ws.w[i];
            stats.residual_norm = vecNorm2(m, &ws.r[0]);
            stats.normal_rel_res = stats.residual_norm / b_safe;
            stats.converged = (stats.normal_rel_res <= tol * 10.0);
            if (stats.converged) return stats;
        }

        // z = A^T * r
        matvecAT(ws.mat, &ws.r[0], &ws.z[0]);
        const double beta = rr_new / rr_old;
        for (uint j = 0; j < n; j++) {
            ws.p[j] = ws.z[j] + beta * ws.p[j];
        }
        rr_old = rr_new;
    }

    return stats;
}
