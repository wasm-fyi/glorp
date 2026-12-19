module banded_chol;

import core.simd;
import ldc.simd : loadUnaligned;
import ldc.intrinsics : llvm_sqrt, llvm_fabs;
import graph_rcm;

@nogc nothrow:

enum int MAX_BAND = 64;
enum int BAND_STRIDE = MAX_BAND + 1;

struct BandedCholesky {
    int n;
    int bw;
    int stride;
    double[MAX_N * BAND_STRIDE] l_band; // l_band[i * stride + (bw - (i - j))] = L[i, j] for max(0, i-bw) <= j <= i
}

pragma(inline, true)
double dotSimd(const(double)* a, const(double)* b, int len) {
    double2 acc = 0.0;
    int i = 0;
    for (; i + 2 <= len; i += 2) {
        double2 va = loadUnaligned!double2(a + i);
        double2 vb = loadUnaligned!double2(b + i);
        acc += va * vb;
    }
    double s = acc[0] + acc[1];
    if (i < len) s += a[i] * b[i];
    return s;
}

/// Packs reordered symmetric CSR matrix into lower-band storage and factors A_perm = L * L^T.
bool factorBandedCholesky(const(CsrGraphMatrix)* A, int bw, BandedCholesky* bc) {
    if (bw > MAX_BAND) return false;
    const int n = A.n;
    const int stride = bw + 1;
    bc.n = n;
    bc.bw = bw;
    bc.stride = stride;

    const int total = n * stride;
    for (int idx = 0; idx < total; ++idx) bc.l_band[idx] = 0.0;

    for (int i = 0; i < n; ++i) {
        double* row_i = &bc.l_band[i * stride];
        for (int k = A.row_ptr[i]; k < A.row_ptr[i + 1]; ++k) {
            int j = A.col_idx[k];
            if (j <= i && (i - j) <= bw) {
                row_i[bw - (i - j)] = A.val[k];
            }
        }
    }

    for (int i = 0; i < n; ++i) {
        double* row_i = &bc.l_band[i * stride];
        int j_min = (i > bw) ? (i - bw) : 0;

        for (int j = j_min; j < i; ++j) {
            const(double)* row_j = &bc.l_band[j * stride];
            int k_min = (i > bw) ? (i - bw) : 0;
            if (j - bw > k_min) k_min = j - bw;

            int len = j - k_min;
            double s = row_i[bw - (i - j)];
            if (len > 0) {
                const(double)* pi = row_i + (bw - (i - k_min));
                const(double)* pj = row_j + (bw - (j - k_min));
                s -= dotSimd(pi, pj, len);
            }
            row_i[bw - (i - j)] = s / row_j[bw];
        }

        int off_len = i - j_min;
        double diag = row_i[bw];
        if (off_len > 0) {
            const(double)* pi = row_i + (bw - off_len);
            diag -= dotSimd(pi, pi, off_len);
        }
        if (!(diag > 1e-14)) return false;
        row_i[bw] = llvm_sqrt(diag);
    }
    return true;
}

/// Solves L * L^T * x = b using banded factor L.
void solveBandedCholesky(const(BandedCholesky)* bc, const(double)* b, double* x) {
    const int n = bc.n;
    const int bw = bc.bw;
    const int stride = bc.stride;

    // Forward solve: L * y = b
    for (int i = 0; i < n; ++i) {
        const(double)* row_i = &bc.l_band[i * stride];
        int j_min = (i > bw) ? (i - bw) : 0;
        int len = i - j_min;
        double s = b[i];
        if (len > 0) {
            s -= dotSimd(row_i + (bw - len), x + j_min, len);
        }
        x[i] = s / row_i[bw];
    }

    // Backward solve: L^T * x = y
    for (int i = n - 1; i >= 0; --i) {
        const(double)* row_i = &bc.l_band[i * stride];
        double xi = x[i] / row_i[bw];
        x[i] = xi;

        int j_min = (i > bw) ? (i - bw) : 0;
        for (int j = j_min; j < i; ++j) {
            x[j] -= row_i[bw - (i - j)] * xi;
        }
    }
}

/// Verifies original unpermuted residual ||A * x - b||_inf / ||b||_inf.
double verifyCsrResidual(const(CsrGraphMatrix)* A, const(double)* x, const(double)* b) {
    double max_err = 0.0;
    double max_b = 1e-15;
    for (int i = 0; i < A.n; ++i) {
        double ab = llvm_fabs(b[i]);
        if (ab > max_b) max_b = ab;
        double ax = 0.0;
        for (int k = A.row_ptr[i]; k < A.row_ptr[i + 1]; ++k) {
            ax += A.val[k] * x[A.col_idx[k]];
        }
        double err = llvm_fabs(ax - b[i]);
        if (err > max_err) max_err = err;
    }
    return max_err / max_b;
}
