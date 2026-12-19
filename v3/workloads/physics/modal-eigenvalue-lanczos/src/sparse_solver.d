module sparse_solver;

import types;

extern (C) {
    double rt_fabs(double x);
    double rt_relaxed_dot_f64(const double* a, const double* b, int n);
}

/**
 * Sparse CSR matrix-vector multiply: y = S * x.
 */
void csrMatVec(ref const SparseCSR S, const double* x, double* y) {
    int n = S.n;
    for (int i = 0; i < n; i++) {
        int start = S.rowPtr[i];
        int end = S.rowPtr[i + 1];
        double sum = 0.0;
        for (int k = start; k < end; k++) {
            sum += S.val[k] * x[S.colIdx[k]];
        }
        y[i] = sum;
    }
}

/**
 * Builds shifted skyline system A = K - sigma * M and factors A = L * D * L^T.
 */
void factorShiftedSkyline(ref LanczosWorkspace ws, double sigma) {
    int n = ws.numDof;
    ws.A.n = n;

    // Determine skyline column heights from union of K and M sparsity
    int totalBand = 0;
    for (int j = 0; j < n; j++) {
        int top = j;
        int kStart = ws.K.rowPtr[j];
        int kEnd = ws.K.rowPtr[j + 1];
        for (int p = kStart; p < kEnd; p++) {
            int col = ws.K.colIdx[p];
            if (col < top) top = col;
        }
        int mStart = ws.M.rowPtr[j];
        int mEnd = ws.M.rowPtr[j + 1];
        for (int p = mStart; p < mEnd; p++) {
            int col = ws.M.colIdx[p];
            if (col < top) top = col;
        }
        ws.A.colTop[j] = top;
        ws.A.colOff[j] = totalBand;
        totalBand += (j - top);
    }
    ws.A.totalBand = totalBand;

    for (int i = 0; i < totalBand; i++) ws.A.band[i] = 0.0;
    for (int j = 0; j < n; j++) ws.A.diag[j] = 0.0;

    // Populate lower triangle + diagonal from K - sigma * M
    for (int j = 0; j < n; j++) {
        int top = ws.A.colTop[j];
        int off = ws.A.colOff[j];
        for (int p = ws.K.rowPtr[j]; p < ws.K.rowPtr[j + 1]; p++) {
            int c = ws.K.colIdx[p];
            if (c == j) ws.A.diag[j] += ws.K.val[p];
            else if (c < j && c >= top) ws.A.band[off + (c - top)] += ws.K.val[p];
        }
        for (int p = ws.M.rowPtr[j]; p < ws.M.rowPtr[j + 1]; p++) {
            int c = ws.M.colIdx[p];
            if (c == j) ws.A.diag[j] -= sigma * ws.M.val[p];
            else if (c < j && c >= top) ws.A.band[off + (c - top)] -= sigma * ws.M.val[p];
        }
    }

    // Skyline LDL^T factorization with relaxed-SIMD inner dot product
    for (int j = 0; j < n; j++) {
        int topJ = ws.A.colTop[j];
        int offJ = ws.A.colOff[j];
        double dJ = ws.A.diag[j];

        for (int k = topJ; k < j; k++) {
            int topK = ws.A.colTop[k];
            int offK = ws.A.colOff[k];
            int start = (topJ > topK) ? topJ : topK;
            double lJK = ws.A.band[offJ + (k - topJ)];
            int len = k - start;
            if (len > 0) {
                for (int t = 0; t < len; t++) {
                    int s = start + t;
                    ws.scratch[t] = ws.A.diag[s] * ws.A.band[offK + (s - topK)];
                }
                lJK -= rt_relaxed_dot_f64(&ws.A.band[offJ + (start - topJ)], &ws.scratch[0], len);
            }
            double dK = ws.A.diag[k];
            double lNorm = lJK / dK;
            ws.A.band[offJ + (k - topJ)] = lNorm;
            dJ -= lNorm * lNorm * dK;
        }
        if (rt_fabs(dJ) < 1e-12) dJ = (dJ >= 0.0) ? 1e-12 : -1e-12;
        ws.A.diag[j] = dJ;
    }
}

/**
 * Solves (K - sigma * M) * x = rhs in-place on `x`.
 */
void solveShiftedSkyline(ref const SkylineSys A, double* x) {
    int n = A.n;
    // Forward solve L * y = rhs
    for (int j = 0; j < n; j++) {
        int top = A.colTop[j];
        int off = A.colOff[j];
        double sum = x[j];
        for (int k = top; k < j; k++) {
            sum -= A.band[off + (k - top)] * x[k];
        }
        x[j] = sum;
    }
    // Diagonal solve D * z = y
    for (int j = 0; j < n; j++) {
        x[j] /= A.diag[j];
    }
    // Backward solve L^T * x = z
    for (int j = n - 1; j >= 0; j--) {
        int top = A.colTop[j];
        int off = A.colOff[j];
        double xJ = x[j];
        for (int k = top; k < j; k++) {
            x[k] -= A.band[off + (k - top)] * xJ;
        }
    }
}
