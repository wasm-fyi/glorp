module fem_assembly;

import types;

extern (C) {
    void* memset(void* dst, int c, size_t n);
    double rt_sqrt(double x);
    double rt_fabs(double x);
}

private void addBeam(ref LanczosWorkspace ws, int n0, int n1, double ea, double ei, double rhoA) {
    if (ws.numElems >= MAX_ELEMS) return;
    BeamElem e;
    e.n0 = n0;
    e.n1 = n1;
    e.ea = ea;
    e.ei = ei;
    e.rhoA = rhoA;
    ws.elems[ws.numElems++] = e;
}

private void clearAssembly(ref LanczosWorkspace ws) {
    ws.numNodes = 0;
    ws.numElems = 0;
    ws.numDof = 0;
    memset(&ws.fixedMask[0], 0, MAX_NODES);
    memset(&ws.lumpMass[0], 0, MAX_DOF * double.sizeof);
    memset(&ws.tmpK[0], 0, MAX_DOF * MAX_DOF * double.sizeof);
    memset(&ws.tmpM[0], 0, MAX_DOF * MAX_DOF * double.sizeof);
}

/**
 * CAD Assembly 0: Ribbed L-Bracket Cantilever Frame (40 nodes, 2D Euler-Bernoulli frame + cross-ribs).
 * Fixed at vertical mounting flange; carries concentrated sensor mass at tip.
 */
void buildLBracketAssembly(ref LanczosWorkspace ws) {
    clearAssembly(ws);
    // Vertical leg: 5x2 grid (x in [0, 0.45], y in [0, 1.6])
    for (int row = 0; row < 5; row++) {
        for (int col = 0; col < 2; col++) {
            int idx = ws.numNodes++;
            ws.nodeX[idx] = col * 0.45;
            ws.nodeY[idx] = row * 0.40;
            if (row == 0) ws.fixedMask[idx] = 7; // clamped base
        }
    }
    // Horizontal cantilever arm: 10x2 grid extending from corner (x in [0.9, 4.5], y in [1.2, 1.6])
    for (int step = 0; step < 9; step++) {
        for (int row = 0; row < 2; row++) {
            int idx = ws.numNodes++;
            ws.nodeX[idx] = 0.90 + step * 0.40;
            ws.nodeY[idx] = 1.20 + row * 0.40;
        }
    }

    // Add lumped payload masses at cantilever tip
    ws.lumpMass[(ws.numNodes - 2) * 3 + 0] = 3.5;
    ws.lumpMass[(ws.numNodes - 2) * 3 + 1] = 3.5;
    ws.lumpMass[(ws.numNodes - 1) * 3 + 0] = 3.5;
    ws.lumpMass[(ws.numNodes - 1) * 3 + 1] = 3.5;

    enum double EA = 2.1e7;
    enum double EI = 4.2e4;
    enum double RHO_A = 6.2;

    // Vertical leg columns & cross-ribs
    for (int row = 0; row < 4; row++) {
        int a = row * 2;
        int b = row * 2 + 1;
        int c = (row + 1) * 2;
        int d = (row + 1) * 2 + 1;
        addBeam(ws, a, c, EA, EI, RHO_A);
        addBeam(ws, b, d, EA, EI, RHO_A);
        addBeam(ws, c, d, EA, EI * 0.8, RHO_A);
        addBeam(ws, a, d, EA * 0.5, EI * 0.25, RHO_A * 0.6);
    }

    // Connect corner (nodes 6,7,8,9) to start of horizontal arm (nodes 10,11)
    addBeam(ws, 6, 10, EA, EI, RHO_A);
    addBeam(ws, 8, 11, EA, EI, RHO_A);
    addBeam(ws, 7, 10, EA, EI, RHO_A);
    addBeam(ws, 9, 11, EA, EI, RHO_A);
    addBeam(ws, 7, 11, EA * 0.6, EI * 0.3, RHO_A * 0.7);
    addBeam(ws, 10, 11, EA, EI * 0.8, RHO_A);

    // Horizontal arm chords, verticals, and diagonal Warren ribs
    for (int step = 0; step < 8; step++) {
        int b0 = 10 + step * 2;
        int t0 = b0 + 1;
        int b1 = b0 + 2;
        int t1 = b0 + 3;
        addBeam(ws, b0, b1, EA, EI, RHO_A);
        addBeam(ws, t0, t1, EA, EI, RHO_A);
        addBeam(ws, b1, t1, EA, EI * 0.8, RHO_A);
        addBeam(ws, b0, t1, EA * 0.55, EI * 0.25, RHO_A * 0.6);
    }

    assembleGlobalKM(ws);
}

/**
 * CAD Assembly 1: Ribbed Arch Bridge Truss Frame (26 nodes, pinned abutments).
 */
void buildArchTrussAssembly(ref LanczosWorkspace ws) {
    clearAssembly(ws);
    enum int SPANS = 12;
    // Bottom deck nodes 0..12
    for (int i = 0; i <= SPANS; i++) {
        int idx = ws.numNodes++;
        ws.nodeX[idx] = i * 0.8;
        ws.nodeY[idx] = 0.0;
        if (i == 0 || i == SPANS) ws.fixedMask[idx] = 3; // pinned supports (ux, uy fixed)
    }
    // Top parabolic arch nodes 13..25
    for (int i = 0; i <= SPANS; i++) {
        int idx = ws.numNodes++;
        double u = (cast(double)i / SPANS) * 2.0 - 1.0;
        ws.nodeX[idx] = i * 0.8;
        ws.nodeY[idx] = 0.45 + 1.15 * (1.0 - u * u);
    }

    enum double EA = 3.2e7;
    enum double EI = 6.5e4;
    enum double RHO_A = 7.8;

    for (int i = 0; i < SPANS; i++) {
        int b0 = i;
        int b1 = i + 1;
        int t0 = 13 + i;
        int t1 = 13 + i + 1;
        addBeam(ws, b0, b1, EA, EI, RHO_A);
        addBeam(ws, t0, t1, EA, EI, RHO_A);
        addBeam(ws, b0, t0, EA * 0.7, EI * 0.6, RHO_A * 0.8);
        if ((i & 1) == 0) {
            addBeam(ws, b0, t1, EA * 0.5, EI * 0.2, RHO_A * 0.6);
        } else {
            addBeam(ws, b1, t0, EA * 0.5, EI * 0.2, RHO_A * 0.6);
        }
    }
    addBeam(ws, SPANS, 13 + SPANS, EA * 0.7, EI * 0.6, RHO_A * 0.8);

    assembleGlobalKM(ws);
}

private void assembleGlobalKM(ref LanczosWorkspace ws) {
    // Map free DOFs
    int dofCount = 0;
    for (int n = 0; n < ws.numNodes; n++) {
        ubyte mask = ws.fixedMask[n];
        for (int c = 0; c < 3; c++) {
            if ((mask & (1 << c)) != 0) {
                ws.dofMap[n * 3 + c] = -1;
            } else {
                ws.dofMap[n * 3 + c] = dofCount++;
            }
        }
    }
    ws.numDof = dofCount;

    // Assemble Euler-Bernoulli 2D frame element K_e (6x6) & consistent M_e (6x6)
    for (int eIdx = 0; eIdx < ws.numElems; eIdx++) {
        BeamElem e = ws.elems[eIdx];
        double dx = ws.nodeX[e.n1] - ws.nodeX[e.n0];
        double dy = ws.nodeY[e.n1] - ws.nodeY[e.n0];
        double L = rt_sqrt(dx * dx + dy * dy);
        if (L < 1e-12) continue;
        double c = dx / L;
        double s = dy / L;
        double L2 = L * L;
        double L3 = L2 * L;

        // Local stiffness matrix entries
        double kA = e.ea / L;
        double k12 = 12.0 * e.ei / L3;
        double k6 = 6.0 * e.ei / L2;
        double k4 = 4.0 * e.ei / L;
        double k2 = 2.0 * e.ei / L;

        double[6][6] kl = 0.0;
        kl[0][0] = kA;   kl[0][3] = -kA;
        kl[3][0] = -kA;  kl[3][3] = kA;

        kl[1][1] = k12;  kl[1][2] = k6;   kl[1][4] = -k12; kl[1][5] = k6;
        kl[2][1] = k6;   kl[2][2] = k4;   kl[2][4] = -k6;  kl[2][5] = k2;
        kl[4][1] = -k12; kl[4][2] = -k6;  kl[4][4] = k12;  kl[4][5] = -k6;
        kl[5][1] = k6;   kl[5][2] = k2;   kl[5][4] = -k6;  kl[5][5] = k4;

        // Consistent mass matrix (scaled by rhoA * L / 420)
        double mf = (e.rhoA * L) / 420.0;
        double[6][6] ml = 0.0;
        ml[0][0] = 140.0 * mf; ml[0][3] = 70.0 * mf;
        ml[3][0] = 70.0 * mf;  ml[3][3] = 140.0 * mf;

        ml[1][1] = 156.0 * mf;      ml[1][2] = 22.0 * L * mf;  ml[1][4] = 54.0 * mf;       ml[1][5] = -13.0 * L * mf;
        ml[2][1] = 22.0 * L * mf;   ml[2][2] = 4.0 * L2 * mf;  ml[2][4] = 13.0 * L * mf;   ml[2][5] = -3.0 * L2 * mf;
        ml[4][1] = 54.0 * mf;       ml[4][2] = 13.0 * L * mf;  ml[4][4] = 156.0 * mf;      ml[4][5] = -22.0 * L * mf;
        ml[5][1] = -13.0 * L * mf;  ml[5][2] = -3.0 * L2 * mf; ml[5][4] = -22.0 * L * mf;  ml[5][5] = 4.0 * L2 * mf;

        // Rotation T (6x6)
        double[6][6] T = 0.0;
        T[0][0] = c;  T[0][1] = s;
        T[1][0] = -s; T[1][1] = c;
        T[2][2] = 1.0;
        T[3][3] = c;  T[3][4] = s;
        T[4][3] = -s; T[4][4] = c;
        T[5][5] = 1.0;

        int[6] gdof;
        gdof[0] = ws.dofMap[e.n0 * 3 + 0];
        gdof[1] = ws.dofMap[e.n0 * 3 + 1];
        gdof[2] = ws.dofMap[e.n0 * 3 + 2];
        gdof[3] = ws.dofMap[e.n1 * 3 + 0];
        gdof[4] = ws.dofMap[e.n1 * 3 + 1];
        gdof[5] = ws.dofMap[e.n1 * 3 + 2];

        // Compute T^T * kl * T and T^T * ml * T into global dense accumulators
        double[6][6] tmpK_e = 0.0;
        double[6][6] tmpM_e = 0.0;
        for (int i = 0; i < 6; i++) {
            for (int j = 0; j < 6; j++) {
                double sk = 0.0, sm = 0.0;
                for (int p = 0; p < 6; p++) {
                    sk += kl[i][p] * T[p][j];
                    sm += ml[i][p] * T[p][j];
                }
                tmpK_e[i][j] = sk;
                tmpM_e[i][j] = sm;
            }
        }
        for (int i = 0; i < 6; i++) {
            int gi = gdof[i];
            if (gi < 0) continue;
            for (int j = 0; j < 6; j++) {
                int gj = gdof[j];
                if (gj < 0) continue;
                double gk = 0.0, gm = 0.0;
                for (int p = 0; p < 6; p++) {
                    gk += T[p][i] * tmpK_e[p][j];
                    gm += T[p][i] * tmpM_e[p][j];
                }
                ws.tmpK[gi * dofCount + gj] += gk;
                ws.tmpM[gi * dofCount + gj] += gm;
            }
        }
    }

    // Add nodal lumped payload masses
    for (int n = 0; n < ws.numNodes; n++) {
        for (int c = 0; c < 3; c++) {
            int g = ws.dofMap[n * 3 + c];
            if (g >= 0) {
                ws.tmpM[g * dofCount + g] += ws.lumpMass[n * 3 + c];
            }
        }
    }

    // Extract sparse CSR for K and M
    buildCSRFromDense(dofCount, &ws.tmpK[0], ws.K);
    buildCSRFromDense(dofCount, &ws.tmpM[0], ws.M);
}

private void buildCSRFromDense(int n, const double* mat, ref SparseCSR csr) {
    csr.n = n;
    int nnz = 0;
    for (int i = 0; i < n; i++) {
        csr.rowPtr[i] = nnz;
        for (int j = 0; j < n; j++) {
            double v = mat[i * n + j];
            if (rt_fabs(v) > 1e-13) {
                if (nnz < MAX_NNZ) {
                    csr.colIdx[nnz] = j;
                    csr.val[nnz] = v;
                    nnz++;
                }
            }
        }
    }
    csr.rowPtr[n] = nnz;
    csr.nnz = nnz;
}
