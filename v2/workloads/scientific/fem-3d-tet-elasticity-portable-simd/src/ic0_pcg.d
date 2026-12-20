module ic0_pcg;

import math_pure;
import tet_mesh;
import elasticity_bsr;

@nogc nothrow:

struct BlockIc0Precond {
    int n_nodes;
    int[MAX_NODES3D] diag_idx;
    double[3][3][MAX_BSR_BLOCKS] L = 0.0;     // Lower-triangular 3x3 blocks (with Cholesky diag in diag_idx)
    double[3][3][MAX_NODES3D] D_inv = 0.0;    // Inverse of diagonal 3x3 Cholesky factors
}

struct Ic0PcgStats {
    int iters;
    double rel_res;
    double max_disp;
}

private void invertLower3x3(const ref double[3][3] L, ref double[3][3] Linv) {
    // Invert lower-triangular 3x3 matrix L
    for (int r = 0; r < 3; r++)
        for (int c = 0; c < 3; c++)
            Linv[r][c] = 0.0;

    double d0 = absD(L[0][0]) > 1e-14 ? L[0][0] : 1e-14;
    double d1 = absD(L[1][1]) > 1e-14 ? L[1][1] : 1e-14;
    double d2 = absD(L[2][2]) > 1e-14 ? L[2][2] : 1e-14;

    Linv[0][0] = 1.0 / d0;
    Linv[1][0] = -L[1][0] * Linv[0][0] / d1;
    Linv[1][1] = 1.0 / d1;
    Linv[2][0] = -(L[2][0] * Linv[0][0] + L[2][1] * Linv[1][0]) / d2;
    Linv[2][1] = -(L[2][1] * Linv[1][1]) / d2;
    Linv[2][2] = 1.0 / d2;
}

private bool factor3x3Chol(ref double[3][3] A, ref double[3][3] Lout) {
    for (int r = 0; r < 3; r++)
        for (int c = 0; c < 3; c++)
            Lout[r][c] = 0.0;

    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < i; j++) {
            double s = A[i][j];
            for (int k = 0; k < j; k++) s -= Lout[i][k] * Lout[j][k];
            Lout[i][j] = s / Lout[j][j];
        }
        double d = A[i][i];
        for (int k = 0; k < i; k++) d -= Lout[i][k] * Lout[i][k];
        if (d <= 1e-12) return false;
        Lout[i][i] = sqrtD(d);
    }
    return true;
}

void buildBlockIc0(const BsrMatrix* bsr, BlockIc0Precond* ic) {
    int n = bsr.n_nodes;
    ic.n_nodes = n;

    for (int k = 0; k < bsr.nnzb; k++) {
        for (int r = 0; r < 3; r++)
            for (int c = 0; c < 3; c++)
                ic.L[k][r][c] = bsr.blocks[k][r][c];
    }

    for (int i = 0; i < n; i++) {
        ic.diag_idx[i] = bsr.diag_idx[i];
        int rs = bsr.row_ptr[i];
        int di = bsr.diag_idx[i];

        // Subtract L_{ik} * L_{jk}^T for k < i in lower triangle (j <= i)
        for (int p = rs; p <= di; p++) {
            int j = bsr.col_idx[p];
            // Update block (i, j) using common neighbors k < j
            double[3][3] upd;
            for (int r = 0; r < 3; r++)
                for (int c = 0; c < 3; c++)
                    upd[r][c] = ic.L[p][r][c];

            int q = bsr.row_ptr[j];
            int r_idx = rs;
            int q_end = bsr.diag_idx[j];
            while (r_idx < p && q < q_end) {
                int ci = bsr.col_idx[r_idx];
                int cj = bsr.col_idx[q];
                if (ci == cj) {
                    // upd -= L[r_idx] * L[q]^T
                    for (int a = 0; a < 3; a++) {
                        for (int b = 0; b < 3; b++) {
                            double s = 0.0;
                            for (int m = 0; m < 3; m++) {
                                s += ic.L[r_idx][a][m] * ic.L[q][b][m];
                            }
                            upd[a][b] -= s;
                        }
                    }
                    r_idx++;
                    q++;
                } else if (ci < cj) {
                    r_idx++;
                } else {
                    q++;
                }
            }

            if (p < di) {
                // Solve L_{ij} * L_{jj}^T = upd  =>  L_{ij} = upd * (L_{jj}^{-1})^T
                for (int a = 0; a < 3; a++) {
                    for (int b = 0; b < 3; b++) {
                        double s = 0.0;
                        for (int m = 0; m < 3; m++) {
                            s += upd[a][m] * ic.D_inv[j][b][m];
                        }
                        ic.L[p][a][b] = s;
                    }
                }
            } else {
                // Diagonal block factor: upd = L_{ii} * L_{ii}^T
                double[3][3] Ldiag;
                if (!factor3x3Chol(upd, Ldiag)) {
                    // Fallback to diagonal shift on original block if IC(0) pivot drops
                    double[3][3] orig = bsr.blocks[di];
                    orig[0][0] *= 1.05; orig[1][1] *= 1.05; orig[2][2] *= 1.05;
                    factor3x3Chol(orig, Ldiag);
                }
                ic.L[di] = Ldiag;
                invertLower3x3(Ldiag, ic.D_inv[i]);
            }
        }
    }
}

private void applyBlockIc0(const BsrMatrix* bsr, const BlockIc0Precond* ic,
                          const double* r_vec, double* z_vec) {
    int n = bsr.n_nodes;

    // Forward solve: L * y = r (into z_vec)
    for (int i = 0; i < n; i++) {
        double[3] rhs = [ r_vec[i * 3 + 0], r_vec[i * 3 + 1], r_vec[i * 3 + 2] ];
        int rs = bsr.row_ptr[i];
        int di = ic.diag_idx[i];
        for (int k = rs; k < di; k++) {
            int j = bsr.col_idx[k];
            for (int a = 0; a < 3; a++) {
                rhs[a] -= ic.L[k][a][0] * z_vec[j * 3 + 0] +
                          ic.L[k][a][1] * z_vec[j * 3 + 1] +
                          ic.L[k][a][2] * z_vec[j * 3 + 2];
            }
        }
        // z_i = L_{ii}^{-1} * rhs
        for (int a = 0; a < 3; a++) {
            z_vec[i * 3 + a] = ic.D_inv[i][a][0] * rhs[0] +
                               ic.D_inv[i][a][1] * rhs[1] +
                               ic.D_inv[i][a][2] * rhs[2];
        }
    }

    // Backward solve: L^T * z = y
    for (int i = n - 1; i >= 0; i--) {
        double[3] yi = [ z_vec[i * 3 + 0], z_vec[i * 3 + 1], z_vec[i * 3 + 2] ];
        // First solve L_{ii}^T * z_i = y_i using (L_{ii}^{-1})^T
        double[3] zi;
        for (int a = 0; a < 3; a++) {
            zi[a] = ic.D_inv[i][0][a] * yi[0] +
                    ic.D_inv[i][1][a] * yi[1] +
                    ic.D_inv[i][2][a] * yi[2];
        }
        z_vec[i * 3 + 0] = zi[0];
        z_vec[i * 3 + 1] = zi[1];
        z_vec[i * 3 + 2] = zi[2];

        // Subtract L_{ji}^T * z_i from y_j for j < i (stored in row i before diag)
        int rs = bsr.row_ptr[i];
        int di = ic.diag_idx[i];
        for (int k = rs; k < di; k++) {
            int j = bsr.col_idx[k];
            for (int b = 0; b < 3; b++) {
                z_vec[j * 3 + b] -= ic.L[k][0][b] * zi[0] +
                                    ic.L[k][1][b] * zi[1] +
                                    ic.L[k][2][b] * zi[2];
            }
        }
    }
}

void bsrMatVec(const BsrMatrix* bsr, const double* x, double* y) {
    int n = bsr.n_nodes;
    for (int i = 0; i < n; i++) {
        double y0 = 0.0, y1 = 0.0, y2 = 0.0;
        int rs = bsr.row_ptr[i];
        int re = bsr.row_ptr[i + 1];
        for (int k = rs; k < re; k++) {
            int j = bsr.col_idx[k];
            double x0 = x[j * 3 + 0];
            double x1 = x[j * 3 + 1];
            double x2 = x[j * 3 + 2];
            y0 += bsr.blocks[k][0][0] * x0 + bsr.blocks[k][0][1] * x1 + bsr.blocks[k][0][2] * x2;
            y1 += bsr.blocks[k][1][0] * x0 + bsr.blocks[k][1][1] * x1 + bsr.blocks[k][1][2] * x2;
            y2 += bsr.blocks[k][2][0] * x0 + bsr.blocks[k][2][1] * x1 + bsr.blocks[k][2][2] * x2;
        }
        y[i * 3 + 0] = y0;
        y[i * 3 + 1] = y1;
        y[i * 3 + 2] = y2;
    }
}

Ic0PcgStats solveIc0Pcg(const BsrMatrix* bsr, const BlockIc0Precond* ic, double* u, int max_iters) {
    __gshared double[MAX_NODES3D * 3] r = 0.0;
    __gshared double[MAX_NODES3D * 3] z = 0.0;
    __gshared double[MAX_NODES3D * 3] p = 0.0;
    __gshared double[MAX_NODES3D * 3] Ap = 0.0;

    int ndof = bsr.n_nodes * 3;
    double rhs_norm2 = 0.0;
    for (int i = 0; i < ndof; i++) {
        u[i] = 0.0;
        r[i] = bsr.rhs[i];
        rhs_norm2 += r[i] * r[i];
    }

    applyBlockIc0(bsr, ic, r.ptr, z.ptr);
    double rz = 0.0;
    double r_norm2 = rhs_norm2;
    for (int i = 0; i < ndof; i++) {
        p[i] = z[i];
        rz += r[i] * z[i];
    }

    double tol2 = 1e-18 * (rhs_norm2 > 1.0 ? rhs_norm2 : 1.0);
    int iter = 0;
    for (; iter < max_iters; iter++) {
        if (r_norm2 <= tol2) break;

        bsrMatVec(bsr, p.ptr, Ap.ptr);
        double pAp = 0.0;
        for (int i = 0; i < ndof; i++) pAp += p[i] * Ap[i];
        if (absD(pAp) < 1e-30) break;

        double alpha = rz / pAp;
        r_norm2 = 0.0;
        for (int i = 0; i < ndof; i++) {
            u[i] += alpha * p[i];
            r[i] -= alpha * Ap[i];
            r_norm2 += r[i] * r[i];
        }

        applyBlockIc0(bsr, ic, r.ptr, z.ptr);
        double rz_next = 0.0;
        for (int i = 0; i < ndof; i++) rz_next += r[i] * z[i];

        double beta = rz_next / (absD(rz) > 1e-30 ? rz : 1e-30);
        for (int i = 0; i < ndof; i++) {
            p[i] = z[i] + beta * p[i];
        }
        rz = rz_next;
    }

    double max_u = 0.0;
    for (int i = 0; i < ndof; i++) {
        double a = absD(u[i]);
        if (a > max_u) max_u = a;
    }

    Ic0PcgStats st;
    st.iters = iter;
    st.rel_res = sqrtD(r_norm2 / (rhs_norm2 > 1e-30 ? rhs_norm2 : 1.0));
    st.max_disp = max_u;
    return st;
}
