module feast;

import complex_math;
import gauss_quad;
import dense_solve;

extern(C) @nogc nothrow:

immutable int MAX_N = 64;
immutable int MAX_M0 = 16;

struct FeastWorkspace {
    double[MAX_N * MAX_N] A;
    double[MAX_N * MAX_N] B;
    double[MAX_N * MAX_M0] Q;
    double[MAX_N * MAX_M0] Qproj;
    double[MAX_N * MAX_M0] AQ;
    double[MAX_N * MAX_M0] BQ;
    C64[MAX_N * MAX_N] M_shift;
    C64[MAX_N * MAX_M0] Y_shift;

    // Reduced subspace buffers (size <= MAX_M0 x MAX_M0)
    double[MAX_M0 * MAX_M0] Aq_red;
    double[MAX_M0 * MAX_M0] Bq_red;
    double[MAX_M0 * MAX_M0] U_b;
    double[MAX_M0] sigma_b;
    double[MAX_M0 * MAX_M0] T_whitened;
    double[MAX_M0 * MAX_M0] W_eig;
    double[MAX_M0] evals;
    double[MAX_M0 * MAX_M0] C_lift;

    double[MAX_N] tmp_vec;
    double[MAX_M0] interior_evals;
    double[MAX_M0] interior_res;
    ContourPoint[16] contour;
}

struct FeastResult {
    int n_inside;
    int iters;
    double max_res;
    bool converged;
}

private void mat_vec(int n, const(double)* M, const(double)* x, double* y) {
    for (int i = 0; i < n; i++) {
        double s = 0.0;
        int row = i * n;
        for (int j = 0; j < n; j++) {
            s += M[row + j] * x[j];
        }
        y[i] = s;
    }
}

private double vec_dot(int n, const(double)* a, const(double)* b) {
    double s = 0.0;
    for (int i = 0; i < n; i++) s += a[i] * b[i];
    return s;
}

private double mat_frobenius(int n, const(double)* M) {
    double s = 0.0;
    for (int i = 0; i < n * n; i++) s += M[i] * M[i];
    return dsqrt(s);
}

// Initialize deterministic linearly independent subspace Q (n x m0)
void init_subspace(FeastWorkspace* ws, int n, int m0, ulong seed) {
    ulong s = seed;
    for (int j = 0; j < m0; j++) {
        for (int i = 0; i < n; i++) {
            s += 0x9e3779b97f4a7c15UL;
            ulong z = (s ^ (s >> 30)) * 0xbf58476d1ce4e5b9UL;
            z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL;
            z ^= (z >> 31);
            double v = (cast(double)(z & 0xFFFFFFFFUL) / 4294967296.0) - 0.5;
            // Mix deterministic trigonometric harmonic with PRNG so subspace spans low & high modes
            double angle = PI * cast(double)((i + 1) * (j + 1)) / cast(double)(n + 1);
            double sv, cv;
            dsincos(angle, &sv, &cv);
            ws.Q[i * m0 + j] = 0.65 * v + 0.35 * sv;
        }
    }
    // Modified Gram-Schmidt orthonormalization of columns of Q
    for (int j = 0; j < m0; j++) {
        for (int k = 0; k < j; k++) {
            double dot = 0.0;
            for (int i = 0; i < n; i++) dot += ws.Q[i * m0 + j] * ws.Q[i * m0 + k];
            for (int i = 0; i < n; i++) ws.Q[i * m0 + j] -= dot * ws.Q[i * m0 + k];
        }
        double nrm2 = 0.0;
        for (int i = 0; i < n; i++) nrm2 += ws.Q[i * m0 + j] * ws.Q[i * m0 + j];
        double inv = (nrm2 > 1e-24) ? (1.0 / dsqrt(nrm2)) : 0.0;
        for (int i = 0; i < n; i++) ws.Q[i * m0 + j] *= inv;
    }
}

FeastResult feast_solve(
    FeastWorkspace* ws,
    int n,
    int m0,
    double emin,
    double emax,
    double ellip_ratio,
    int n_gauss,
    bool has_B,
    int max_iter,
    double tol
) {
    FeastResult res;
    res.n_inside = 0;
    res.iters = 0;
    res.max_res = 1.0;
    res.converged = false;

    int n_pts = build_contour(emin, emax, ellip_ratio, n_gauss, ws.contour.ptr);
    double normA = mat_frobenius(n, ws.A.ptr);
    double normB = has_B ? mat_frobenius(n, ws.B.ptr) : dsqrt(cast(double)n);

    for (int iter = 1; iter <= max_iter; iter++) {
        res.iters = iter;

        // Form RHS = B * Q (or Q if B == I) stored temporarily in ws.BQ
        if (has_B) {
            for (int i = 0; i < n; i++) {
                int row = i * n;
                for (int c = 0; c < m0; c++) {
                    double acc = 0.0;
                    for (int k = 0; k < n; k++) acc += ws.B[row + k] * ws.Q[k * m0 + c];
                    ws.BQ[i * m0 + c] = acc;
                }
            }
        } else {
            for (int i = 0; i < n * m0; i++) ws.BQ[i] = ws.Q[i];
        }

        // Accumulate spectral projector Qproj = Re(sum_k w_k * (z_k*B - A)^-1 * B * Q)
        for (int i = 0; i < n * m0; i++) ws.Qproj[i] = 0.0;

        for (int p = 0; p < n_pts; p++) {
            bool ok = solve_shifted_system(
                n, m0,
                ws.contour[p].z,
                ws.A.ptr, ws.B.ptr, has_B,
                ws.BQ.ptr,
                ws.M_shift.ptr, ws.Y_shift.ptr
            );
            if (!ok) {
                return res;
            }
            C64 wp = ws.contour[p].w;
            for (int i = 0; i < n * m0; i++) {
                C64 y = ws.Y_shift[i];
                ws.Qproj[i] += wp.re * y.re - wp.im * y.im;
            }
        }

        // Compute AQ = A * Qproj and BQ = B * Qproj
        for (int i = 0; i < n; i++) {
            int row = i * n;
            for (int c = 0; c < m0; c++) {
                double sa = 0.0;
                double sb = 0.0;
                for (int k = 0; k < n; k++) {
                    double qkc = ws.Qproj[k * m0 + c];
                    sa += ws.A[row + k] * qkc;
                    if (has_B) sb += ws.B[row + k] * qkc;
                }
                ws.AQ[i * m0 + c] = sa;
                ws.BQ[i * m0 + c] = has_B ? sb : ws.Qproj[i * m0 + c];
            }
        }

        // Reduced matrices Aq_red = Qproj^T * AQ, Bq_red = Qproj^T * BQ (m0 x m0 symmetric)
        for (int a = 0; a < m0; a++) {
            for (int b = a; b < m0; b++) {
                double sa = 0.0;
                double sb = 0.0;
                for (int i = 0; i < n; i++) {
                    double qia = ws.Qproj[i * m0 + a];
                    sa += qia * ws.AQ[i * m0 + b];
                    sb += qia * ws.BQ[i * m0 + b];
                }
                ws.Aq_red[a * m0 + b] = sa;
                ws.Aq_red[b * m0 + a] = sa;
                ws.Bq_red[a * m0 + b] = sb;
                ws.Bq_red[b * m0 + a] = sb;
            }
        }

        // Rank-revealing whitening of Bq_red via symmetric Jacobi eigendecomposition
        jacobi_symmetric_eigen(m0, ws.Bq_red.ptr, ws.U_b.ptr, ws.sigma_b.ptr);
        double sig_max = ws.sigma_b[m0 - 1];
        if (sig_max <= 1e-24) {
            return res;
        }
        double rank_tol = sig_max * 1e-11;
        int first_keep = 0;
        while (first_keep < m0 && ws.sigma_b[first_keep] <= rank_tol) {
            first_keep++;
        }
        int r = m0 - first_keep;
        if (r <= 0) {
            return res;
        }

        // Form S_inv_sqrt_U = U_r * Sigma_r^(-1/2) (m0 x r stored in Aq_red? No, use C_lift as m0 x r)
        for (int i = 0; i < m0; i++) {
            for (int j = 0; j < r; j++) {
                int col = first_keep + j;
                ws.C_lift[i * r + j] = ws.U_b[i * m0 + col] / dsqrt(ws.sigma_b[col]);
            }
        }

        // Form T_whitened = C_lift^T * Aq_red * C_lift (r x r)
        // First U_b (reused as m0 x r scratch) = Aq_red * C_lift
        for (int i = 0; i < m0; i++) {
            for (int j = 0; j < r; j++) {
                double acc = 0.0;
                for (int k = 0; k < m0; k++) {
                    acc += ws.Aq_red[i * m0 + k] * ws.C_lift[k * r + j];
                }
                ws.U_b[i * r + j] = acc;
            }
        }
        for (int i = 0; i < r; i++) {
            for (int j = i; j < r; j++) {
                double acc = 0.0;
                for (int k = 0; k < m0; k++) {
                    acc += ws.C_lift[k * r + i] * ws.U_b[k * r + j];
                }
                ws.T_whitened[i * r + j] = acc;
                ws.T_whitened[j * r + i] = acc;
            }
        }

        jacobi_symmetric_eigen(r, ws.T_whitened.ptr, ws.W_eig.ptr, ws.evals.ptr);

        // Lift Ritz vectors into ws.Q[:, 0..r] = Qproj * (C_lift * W_eig)
        // First U_b (m0 x r) = C_lift * W_eig
        for (int i = 0; i < m0; i++) {
            for (int j = 0; j < r; j++) {
                double acc = 0.0;
                for (int k = 0; k < r; k++) {
                    acc += ws.C_lift[i * r + k] * ws.W_eig[k * r + j];
                }
                ws.U_b[i * r + j] = acc;
            }
        }

        for (int i = 0; i < n; i++) {
            for (int j = 0; j < r; j++) {
                double acc = 0.0;
                for (int k = 0; k < m0; k++) {
                    acc += ws.Qproj[i * m0 + k] * ws.U_b[k * r + j];
                }
                ws.Q[i * m0 + j] = acc;
            }
        }

        // Fill remaining columns r..m0 with residual-orthogonalized deterministic vectors if r < m0
        if (r < m0) {
            for (int j = r; j < m0; j++) {
                for (int i = 0; i < n; i++) {
                    double angle = PI * cast(double)((i + 1) * (j + iter + 3)) / cast(double)(n + 1);
                    double sv, cv;
                    dsincos(angle, &sv, &cv);
                    ws.Q[i * m0 + j] = sv + 0.25 * cv;
                }
                for (int k = 0; k < j; k++) {
                    double dot = 0.0;
                    for (int i = 0; i < n; i++) dot += ws.Q[i * m0 + j] * ws.Q[i * m0 + k];
                    for (int i = 0; i < n; i++) ws.Q[i * m0 + j] -= dot * ws.Q[i * m0 + k];
                }
                double nrm2 = 0.0;
                for (int i = 0; i < n; i++) nrm2 += ws.Q[i * m0 + j] * ws.Q[i * m0 + j];
                double inv = (nrm2 > 1e-24) ? (1.0 / dsqrt(nrm2)) : 0.0;
                for (int i = 0; i < n; i++) ws.Q[i * m0 + j] *= inv;
            }
        }

        // Check residuals of eigenvalues strictly inside [emin, emax]
        int cnt = 0;
        double worst = 0.0;
        for (int j = 0; j < r; j++) {
            double lam = ws.evals[j];
            if (lam >= emin && lam <= emax) {
                // Compute residual ||A*x - lam*B*x||_2
                double res2 = 0.0;
                for (int i = 0; i < n; i++) {
                    double ax = 0.0;
                    double bx = 0.0;
                    int row = i * n;
                    for (int k = 0; k < n; k++) {
                        double xk = ws.Q[k * m0 + j];
                        ax += ws.A[row + k] * xk;
                        if (has_B) bx += ws.B[row + k] * xk;
                    }
                    if (!has_B) bx = ws.Q[i * m0 + j];
                    double diff = ax - lam * bx;
                    res2 += diff * diff;
                }
                double denom = normA + dabs(lam) * normB;
                double rel = (denom > 0.0) ? (dsqrt(res2) / denom) : dsqrt(res2);
                ws.interior_evals[cnt] = lam;
                ws.interior_res[cnt] = rel;
                if (rel > worst) worst = rel;
                cnt++;
            }
        }
        res.n_inside = cnt;
        res.max_res = worst;
        if (cnt > 0 && worst <= tol) {
            res.converged = true;
            break;
        }
    }
    return res;
}
