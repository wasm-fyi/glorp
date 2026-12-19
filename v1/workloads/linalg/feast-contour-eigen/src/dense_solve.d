module dense_solve;

import complex_math;

extern(C) @nogc nothrow:

// Solve (z*B - A) * Y = R where A, B are real n x n, R is real n x m0, Y is complex n x m0.
// Uses dense complex LU factorization with partial pivoting in scratch matrix M (n x n).
bool solve_shifted_system(
    int n,
    int m0,
    C64 z,
    const(double)* A,
    const(double)* B,
    bool has_B,
    const(double)* R,
    C64* M,
    C64* Y
) {
    // Assemble M = z*B - A
    for (int i = 0; i < n; i++) {
        int row = i * n;
        for (int j = 0; j < n; j++) {
            double aij = A[row + j];
            if (has_B) {
                double bij = B[row + j];
                M[row + j] = C64(z.re * bij - aij, z.im * bij);
            } else {
                if (i == j) {
                    M[row + j] = C64(z.re - aij, z.im);
                } else {
                    M[row + j] = C64(-aij, 0.0);
                }
            }
        }
    }

    // Copy real RHS R (n x m0) into complex Y (n x m0)
    for (int i = 0; i < n * m0; i++) {
        Y[i] = C64(R[i], 0.0);
    }

    // Gaussian elimination with partial pivoting (simultaneously transforming Y rows)
    for (int k = 0; k < n; k++) {
        int piv = k;
        double max_norm = cabs(M[k * n + k]);
        for (int i = k + 1; i < n; i++) {
            double v = cabs(M[i * n + k]);
            if (v > max_norm) {
                max_norm = v;
                piv = i;
            }
        }
        if (max_norm < 1e-30) {
            return false;
        }

        if (piv != k) {
            for (int j = k; j < n; j++) {
                C64 tmp = M[k * n + j];
                M[k * n + j] = M[piv * n + j];
                M[piv * n + j] = tmp;
            }
            for (int c = 0; c < m0; c++) {
                C64 tmp = Y[k * m0 + c];
                Y[k * m0 + c] = Y[piv * m0 + c];
                Y[piv * m0 + c] = tmp;
            }
        }

        C64 diag = M[k * n + k];
        for (int i = k + 1; i < n; i++) {
            C64 factor = cdiv(M[i * n + k], diag);
            M[i * n + k] = C64(0.0, 0.0);
            for (int j = k + 1; j < n; j++) {
                M[i * n + j] = csub(M[i * n + j], cmul(factor, M[k * n + j]));
            }
            for (int c = 0; c < m0; c++) {
                Y[i * m0 + c] = csub(Y[i * m0 + c], cmul(factor, Y[k * m0 + c]));
            }
        }
    }

    // Back-substitution for all m0 RHS columns
    for (int k = n - 1; k >= 0; k--) {
        C64 diag = M[k * n + k];
        for (int c = 0; c < m0; c++) {
            C64 sum = Y[k * m0 + c];
            for (int j = k + 1; j < n; j++) {
                sum = csub(sum, cmul(M[k * n + j], Y[j * m0 + c]));
            }
            Y[k * m0 + c] = cdiv(sum, diag);
        }
    }
    return true;
}

// Cyclic Jacobi eigensolver for real symmetric m x m matrix S (overwritten; V holds eigenvectors).
// Eigenvalues returned in evals[0..m] sorted ascending.
void jacobi_symmetric_eigen(int m, double* S, double* V, double* evals) {
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < m; j++) {
            V[i * m + j] = (i == j) ? 1.0 : 0.0;
        }
    }

    for (int sweep = 0; sweep < 64; sweep++) {
        double off = 0.0;
        for (int p = 0; p < m - 1; p++) {
            for (int q = p + 1; q < m; q++) {
                double spq = S[p * m + q];
                off += spq * spq;
            }
        }
        if (off < 1e-28) break;

        for (int p = 0; p < m - 1; p++) {
            for (int q = p + 1; q < m; q++) {
                double g = S[p * m + q];
                if (dabs(g) < 1e-16) continue;

                double app = S[p * m + p];
                double aqq = S[q * m + q];
                double tau = (aqq - app) / (2.0 * g);
                double t;
                if (tau >= 0.0) {
                    t = 1.0 / (tau + dsqrt(1.0 + tau * tau));
                } else {
                    t = -1.0 / (-tau + dsqrt(1.0 + tau * tau));
                }
                double c = 1.0 / dsqrt(1.0 + t * t);
                double s = t * c;

                S[p * m + p] = app - t * g;
                S[q * m + q] = aqq + t * g;
                S[p * m + q] = 0.0;
                S[q * m + p] = 0.0;

                for (int r = 0; r < m; r++) {
                    if (r == p || r == q) continue;
                    double srp = S[r * m + p];
                    double srq = S[r * m + q];
                    double nrp = c * srp - s * srq;
                    double nrq = s * srp + c * srq;
                    S[r * m + p] = nrp;
                    S[p * m + r] = nrp;
                    S[r * m + q] = nrq;
                    S[q * m + r] = nrq;
                }

                for (int r = 0; r < m; r++) {
                    double vrp = V[r * m + p];
                    double vrq = V[r * m + q];
                    V[r * m + p] = c * vrp - s * vrq;
                    V[r * m + q] = s * vrp + c * vrq;
                }
            }
        }
    }

    for (int i = 0; i < m; i++) {
        evals[i] = S[i * m + i];
    }

    // Insertion sort ascending
    for (int i = 1; i < m; i++) {
        double key = evals[i];
        int j = i - 1;
        while (j >= 0 && evals[j] > key) {
            evals[j + 1] = evals[j];
            for (int r = 0; r < m; r++) {
                double tmp = V[r * m + j + 1];
                V[r * m + j + 1] = V[r * m + j];
                V[r * m + j] = tmp;
            }
            j--;
        }
        evals[j + 1] = key;
    }
}
