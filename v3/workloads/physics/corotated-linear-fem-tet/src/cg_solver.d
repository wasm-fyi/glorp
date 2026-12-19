module cg_solver;

import mat3;
import mesh;
import corotated;

@nogc nothrow:

extern(C) {
    double cg_dot_simd(const(double)* a, const(double)* b, size_t n);
    void cg_axpy_simd(double* y, double alpha, const(double)* x, size_t n);
    void cg_xpay_simd(double* p, const(double)* z, double beta, size_t n);
    double cg_precond_dot_simd(double* z, const(double)* inv_diag, const(double)* r, size_t n);
    void cg_apply_mask_relaxed(double* v, const(ulong)* free_mask, size_t n);
}

struct SolverWorkspace {
    double[MAX_DOFS] fInt;
    double[MAX_DOFS] rhs;
    double[MAX_DOFS] dv;
    double[MAX_DOFS] r;
    double[MAX_DOFS] z;
    double[MAX_DOFS] p;
    double[MAX_DOFS] ap;
    double[MAX_DOFS] diag;
    double[MAX_DOFS] invDiag;
    double[MAX_DOFS] contactK;
    double[MAX_DOFS] xPred;
    ulong[MAX_DOFS] freeMask;
}

struct StepDiagnostics {
    double strainEnergy;
    double rotTraceSum;
    uint totalCgIters;
    uint contactNodes;
}

// Compute A * p = (massScale * M + contactK + stiffScale * K(R)) * p with Dirichlet masking
private void applySystemMatrix(const ref TetMesh m, ref SolverWorkspace ws,
                               const(double)* p, double massScale, double stiffScale,
                               double* outVec) {
    size_t nd = m.numDofs;
    foreach (i; 0 .. nd) {
        outVec[i] = (massScale * m.mass[i] + ws.contactK[i]) * p[i];
    }
    addStiffnessMatVec(m, p, stiffScale, outVec);
    cg_apply_mask_relaxed(outVec, ws.freeMask.ptr, nd);
}

StepDiagnostics stepCorotatedImplicit(ref TetMesh m, ref SolverWorkspace ws,
                                      double dt, double rayleighM, double rayleighK,
                                      double floorY, double contactStiff,
                                      double tipTorqueZ, uint maxCgIters) {
    StepDiagnostics diagOut;
    diagOut.totalCgIters = 0;
    diagOut.contactNodes = 0;

    size_t nd = m.numDofs;
    foreach (nid; 0 .. m.numNodes) {
        ulong mask = m.pinned[nid] ? 0UL : ~0UL;
        ws.freeMask[nid * 3 + 0] = mask;
        ws.freeMask[nid * 3 + 1] = mask;
        ws.freeMask[nid * 3 + 2] = mask;
    }

    double massScale = 1.0 + dt * rayleighM;
    double stiffScale = dt * (dt + rayleighK);

    // 2 outer corotated rotation-update iterations per implicit step
    foreach (outer; 0 .. 2) {
        // Predictive position xPred = x + dt * v
        foreach (i; 0 .. nd) {
            ws.xPred[i] = m.x[i] + dt * m.v[i];
        }

        double rotTrace = 0.0;
        double energy = updateRotationsAndForces(m, ws.xPred.ptr, ws.fInt.ptr, rotTrace);
        diagOut.strainEnergy = energy;
        diagOut.rotTraceSum = rotTrace;

        // Build RHS = dt * (fInt + fExt + fContact - rayleighM*M*v - rayleighK*K(R)*v)
        foreach (i; 0 .. nd) {
            ws.rhs[i] = 0.0;
            ws.contactK[i] = 0.0;
        }
        // Add -dt * rayleighK * K(R) * v
        addStiffnessMatVec(m, m.v.ptr, -dt * rayleighK, ws.rhs.ptr);

        uint contacts = 0;
        foreach (nid; 0 .. m.numNodes) {
            size_t b = nid * 3;
            double massI = m.mass[b];

            // Gravity along -Y
            double fyExt = -9.81 * massI;
            // Eccentric torsional body force on free tip half to excite large 3D rotation
            double xCoord = m.x0[b + 0];
            double fyTorque = 0.0;
            double fzTorque = 0.0;
            if (xCoord > 0.65) {
                double armY = m.x[b + 1] - 0.65;
                double armZ = m.x[b + 2];
                fyTorque = -tipTorqueZ * armZ * massI;
                fzTorque =  tipTorqueZ * armY * massI;
            }

            // Smooth floor contact penalty at y = floorY
            double fyContact = 0.0;
            double yPred = ws.xPred[b + 1];
            if (yPred < floorY && !m.pinned[nid]) {
                double pen = floorY - yPred;
                fyContact = contactStiff * pen;
                ws.contactK[b + 1] = dt * dt * contactStiff;
                contacts++;
            }

            ws.rhs[b + 0] += dt * (ws.fInt[b + 0] - rayleighM * massI * m.v[b + 0]);
            ws.rhs[b + 1] += dt * (ws.fInt[b + 1] + fyExt + fyTorque + fyContact - rayleighM * massI * m.v[b + 1]);
            ws.rhs[b + 2] += dt * (ws.fInt[b + 2] + fzTorque - rayleighM * massI * m.v[b + 2]);
        }
        diagOut.contactNodes = contacts;
        cg_apply_mask_relaxed(ws.rhs.ptr, ws.freeMask.ptr, nd);

        // Assemble Jacobi diagonal preconditioner for A
        foreach (i; 0 .. nd) {
            ws.diag[i] = massScale * m.mass[i] + ws.contactK[i];
        }
        assembleStiffnessDiag(m, stiffScale, ws.diag.ptr);
        foreach (i; 0 .. nd) {
            double d = ws.diag[i];
            ws.invDiag[i] = (ws.freeMask[i] != 0 && d > 1e-18) ? (1.0 / d) : 0.0;
            ws.dv[i] = 0.0;
            ws.r[i] = ws.rhs[i];
        }

        double rzOld = cg_precond_dot_simd(ws.z.ptr, ws.invDiag.ptr, ws.r.ptr, nd);
        foreach (i; 0 .. nd) {
            ws.p[i] = ws.z[i];
        }

        double rhsNorm2 = cg_dot_simd(ws.rhs.ptr, ws.rhs.ptr, nd);
        double tol2 = 1e-12 * rhsNorm2 + 1e-24;

        uint iters = 0;
        if (rhsNorm2 > 1e-24 && rzOld > 1e-30) {
            while (iters < maxCgIters) {
                iters++;
                applySystemMatrix(m, ws, ws.p.ptr, massScale, stiffScale, ws.ap.ptr);
                double pAp = cg_dot_simd(ws.p.ptr, ws.ap.ptr, nd);
                if (pAp <= 1e-30) break;

                double alpha = rzOld / pAp;
                cg_axpy_simd(ws.dv.ptr, alpha, ws.p.ptr, nd);
                cg_axpy_simd(ws.r.ptr, -alpha, ws.ap.ptr, nd);

                double rNorm2 = cg_dot_simd(ws.r.ptr, ws.r.ptr, nd);
                if (rNorm2 <= tol2) break;

                double rzNew = cg_precond_dot_simd(ws.z.ptr, ws.invDiag.ptr, ws.r.ptr, nd);
                double beta = rzNew / rzOld;
                cg_xpay_simd(ws.p.ptr, ws.z.ptr, beta, nd);
                rzOld = rzNew;
            }
        }
        diagOut.totalCgIters += iters;

        // Update velocity; on final outer iteration commit positions
        cg_axpy_simd(m.v.ptr, 1.0, ws.dv.ptr, nd);
        cg_apply_mask_relaxed(m.v.ptr, ws.freeMask.ptr, nd);
    }

    // Symplectic/Backward-Euler position commit x^{n+1} = x^n + dt * v^{n+1}
    cg_axpy_simd(m.x.ptr, dt, m.v.ptr, nd);
    return diagOut;
}
