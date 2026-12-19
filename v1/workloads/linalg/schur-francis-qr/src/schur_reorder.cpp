#include "schur_reorder.hpp"
#include "francis_qr.hpp"

namespace schur {

void extract_eigenvalues(const DenseMatrix& T, double* wr, double* wi) {
    int n = T.n;
    int i = 0;
    while (i < n) {
        if (i + 1 < n && T(i + 1, i) != 0.0) {
            double a = T(i, i);
            double b = T(i, i + 1);
            double c = T(i + 1, i);
            double d = T(i + 1, i + 1);
            double tr = 0.5 * (a + d);
            double disc = 0.25 * (a - d) * (a - d) + b * c;
            if (disc < 0.0) {
                double im = sqrt(-disc);
                wr[i] = tr;
                wi[i] = im;
                wr[i + 1] = tr;
                wi[i + 1] = -im;
            } else {
                double sr = sqrt(disc);
                wr[i] = tr + sr;
                wi[i] = 0.0;
                wr[i + 1] = tr - sr;
                wi[i + 1] = 0.0;
            }
            i += 2;
        } else {
            wr[i] = T(i, i);
            wi[i] = 0.0;
            i += 1;
        }
    }
}

/* Solve small m x m linear system M * x = b (m <= 4) via Gaussian elimination with complete pivoting. */
static bool solve_small_complete_pivot(int m, double M[4][4], double b[4], double x[4]) {
    int col_perm[4] = {0, 1, 2, 3};
    for (int k = 0; k < m; ++k) {
        int piv_r = k, piv_c = k;
        double maxv = 0.0;
        for (int r = k; r < m; ++r) {
            for (int c = k; c < m; ++c) {
                double v = dabs(M[r][c]);
                if (v > maxv) {
                    maxv = v;
                    piv_r = r;
                    piv_c = c;
                }
            }
        }
        if (maxv <= kSafeMin) return false;
        if (piv_r != k) {
            for (int c = 0; c < m; ++c) {
                double t = M[k][c]; M[k][c] = M[piv_r][c]; M[piv_r][c] = t;
            }
            double tb = b[k]; b[k] = b[piv_r]; b[piv_r] = tb;
        }
        if (piv_c != k) {
            for (int r = 0; r < m; ++r) {
                double t = M[r][k]; M[r][k] = M[r][piv_c]; M[r][piv_c] = t;
            }
            int tc = col_perm[k]; col_perm[k] = col_perm[piv_c]; col_perm[piv_c] = tc;
        }
        double inv_piv = 1.0 / M[k][k];
        for (int r = k + 1; r < m; ++r) {
            double f = M[r][k] * inv_piv;
            M[r][k] = 0.0;
            for (int c = k + 1; c < m; ++c) {
                M[r][c] -= f * M[k][c];
            }
            b[r] -= f * b[k];
        }
    }
    double y[4] = {0, 0, 0, 0};
    for (int k = m - 1; k >= 0; --k) {
        double s = b[k];
        for (int c = k + 1; c < m; ++c) s -= M[k][c] * y[c];
        y[k] = s / M[k][k];
    }
    for (int k = 0; k < m; ++k) x[col_perm[k]] = y[k];
    return true;
}

/*
 * Swap adjacent diagonal blocks T11 (n1 x n1) and T22 (n2 x n2) starting at index j1.
 * n1, n2 in {1, 2}. Implements LAPACK DLAEXC via small Sylvester solve + QR orthonormalization.
 */
static bool swap_adjacent_blocks(DenseMatrix& T, DenseMatrix& Z, int j1, int n1, int n2) {
    int n = T.n;
    int nd = n1 + n2;

    if (n1 == 1 && n2 == 1) {
        /* 1x1 <-> 1x1 Givens swap */
        double t11 = T(j1, j1);
        double t22 = T(j1 + 1, j1 + 1);
        double cs, sn, r;
        givens_rot(T(j1, j1 + 1), t22 - t11, cs, sn, r);
        /* Apply Q^T * T * Q with Q = [cs -sn; sn cs] */
        for (int j = j1; j < n; ++j) {
            double a = T(j1, j), b = T(j1 + 1, j);
            T(j1, j)     = cs * a + sn * b;
            T(j1 + 1, j) = -sn * a + cs * b;
        }
        for (int i = 0; i <= j1 + 1; ++i) {
            double a = T(i, j1), b = T(i, j1 + 1);
            T(i, j1)     = cs * a + sn * b;
            T(i, j1 + 1) = -sn * a + cs * b;
        }
        T(j1 + 1, j1) = 0.0;
        for (int i = 0; i < n; ++i) {
            double a = Z(i, j1), b = Z(i, j1 + 1);
            Z(i, j1)     = cs * a + sn * b;
            Z(i, j1 + 1) = -sn * a + cs * b;
        }
        return true;
    }

    /* Copy local nd x nd block D = [T11 T12; 0 T22] */
    double D[4][4] = {};
    for (int r = 0; r < nd; ++r) {
        for (int c = 0; c < nd; ++c) {
            D[r][c] = T(j1 + r, j1 + c);
        }
    }

    /* Solve Sylvester equation T11 * X - X * T22 = -T12 for X (n1 x n2), size m = n1 * n2 <= 4 */
    int m = n1 * n2;
    double M[4][4] = {};
    double rhs[4] = {};
    double xvec[4] = {};

    /* Vectorize X in row-major order: idx(r, c) = r * n2 + c */
    for (int r = 0; r < n1; ++r) {
        for (int c = 0; c < n2; ++c) {
            int row_eq = r * n2 + c;
            rhs[row_eq] = -D[r][n1 + c];
            /* + sum_k T11(r, k) * X(k, c) */
            for (int k = 0; k < n1; ++k) {
                M[row_eq][k * n2 + c] += D[r][k];
            }
            /* - sum_k X(r, k) * T22(k, c) */
            for (int k = 0; k < n2; ++k) {
                M[row_eq][r * n2 + k] -= D[n1 + k][n1 + c];
            }
        }
    }

    if (!solve_small_complete_pivot(m, M, rhs, xvec)) {
        return false;
    }

    /* Build basis B (nd x n2) = [X; I_{n2}] scaled to avoid overflow, then extend to orthogonal U (nd x nd) */
    double X[2][2] = {};
    double max_x = 1.0;
    for (int r = 0; r < n1; ++r) {
        for (int c = 0; c < n2; ++c) {
            X[r][c] = xvec[r * n2 + c];
            double ax = dabs(X[r][c]);
            if (ax > max_x) max_x = ax;
        }
    }
    double scale = 1.0 / max_x;

    double B[4][2] = {};
    for (int r = 0; r < n1; ++r) {
        for (int c = 0; c < n2; ++c) B[r][c] = X[r][c] * scale;
    }
    for (int r = 0; r < n2; ++r) {
        B[n1 + r][r] = scale;
    }

    /* Compute Householder QR of B (nd x n2) to get full orthogonal U (nd x nd) */
    double U[4][4] = {};
    for (int r = 0; r < nd; ++r) U[r][r] = 1.0;

    for (int k = 0; k < n2; ++k) {
        double ssq = 0.0;
        for (int r = k; r < nd; ++r) ssq += B[r][k] * B[r][k];
        if (ssq == 0.0) continue;
        double norm = sqrt(ssq);
        double alpha = B[k][k];
        double beta = -dsign(norm, alpha);
        double v[4] = {};
        v[k] = alpha - beta;
        for (int r = k + 1; r < nd; ++r) v[r] = B[r][k];
        double vnorm2 = 0.0;
        for (int r = k; r < nd; ++r) vnorm2 += v[r] * v[r];
        if (vnorm2 == 0.0) continue;
        double tau = 2.0 / vnorm2;

        /* Apply reflector from left to B(k..nd-1, k..n2-1) */
        for (int c = k; c < n2; ++c) {
            double dot = 0.0;
            for (int r = k; r < nd; ++r) dot += v[r] * B[r][c];
            double f = tau * dot;
            for (int r = k; r < nd; ++r) B[r][c] -= f * v[r];
        }
        /* Accumulate U = U * H_k (right multiply U(:, k..nd-1)) */
        for (int r = 0; r < nd; ++r) {
            double dot = 0.0;
            for (int c = k; c < nd; ++c) dot += U[r][c] * v[c];
            double f = tau * dot;
            for (int c = k; c < nd; ++c) U[r][c] -= f * v[c];
        }
    }

    /* Check stability: bottom-left (n1 x n2) block of U^T * D * U must be negligible */
    double W[4][4] = {};
    for (int r = 0; r < nd; ++r) {
        for (int c = 0; c < nd; ++c) {
            double s = 0.0;
            for (int k = 0; k < nd; ++k) s += U[k][r] * D[k][c];
            W[r][c] = s;
        }
    }
    double Dnew[4][4] = {};
    for (int r = 0; r < nd; ++r) {
        for (int c = 0; c < nd; ++c) {
            double s = 0.0;
            for (int k = 0; k < nd; ++k) s += W[r][k] * U[k][c];
            Dnew[r][c] = s;
        }
    }
    double dnorm = 0.0;
    for (int r = 0; r < nd; ++r)
        for (int c = 0; c < nd; ++c)
            dnorm = dmax(dnorm, dabs(D[r][c]));
    double lower_err = 0.0;
    for (int r = n2; r < nd; ++r)
        for (int c = 0; c < n2; ++c)
            lower_err = dmax(lower_err, dabs(Dnew[r][c]));
    if (lower_err > dmax(1e-7 * dnorm, 1e-12)) {
        return false;
    }

    /* Apply U^T from left to T(j1..j1+nd-1, j1..n-1) */
    for (int j = j1; j < n; ++j) {
        double tmp[4];
        for (int r = 0; r < nd; ++r) {
            double s = 0.0;
            for (int k = 0; k < nd; ++k) s += U[k][r] * T(j1 + k, j);
            tmp[r] = s;
        }
        for (int r = 0; r < nd; ++r) T(j1 + r, j) = tmp[r];
    }
    /* Apply U from right to T(0..j1+nd-1, j1..j1+nd-1) */
    for (int i = 0; i < j1 + nd; ++i) {
        double tmp[4];
        for (int c = 0; c < nd; ++c) {
            double s = 0.0;
            for (int k = 0; k < nd; ++k) s += T(i, j1 + k) * U[k][c];
            tmp[c] = s;
        }
        for (int c = 0; c < nd; ++c) T(i, j1 + c) = tmp[c];
    }
    /* Zero strictly lower sub-block between the swapped blocks */
    for (int r = n2; r < nd; ++r) {
        for (int c = 0; c < n2; ++c) {
            T(j1 + r, j1 + c) = 0.0;
        }
    }
    /* Accumulate U from right into Z(0..n-1, j1..j1+nd-1) */
    for (int i = 0; i < n; ++i) {
        double tmp[4];
        for (int c = 0; c < nd; ++c) {
            double s = 0.0;
            for (int k = 0; k < nd; ++k) s += Z(i, j1 + k) * U[k][c];
            tmp[c] = s;
        }
        for (int c = 0; c < nd; ++c) Z(i, j1 + c) = tmp[c];
    }

    /* Re-standardize resulting 2x2 diagonal blocks via DLANV2 */
    auto standardize_block = [&](int pos) {
        double a = T(pos, pos), b = T(pos, pos + 1), c = T(pos + 1, pos), d = T(pos + 1, pos + 1);
        double r1r, r1i, r2r, r2i, cs, sn;
        dlanv2_standardize(a, b, c, d, r1r, r1i, r2r, r2i, cs, sn);
        T(pos, pos) = a; T(pos, pos + 1) = b; T(pos + 1, pos) = c; T(pos + 1, pos + 1) = d;
        for (int j = pos + 2; j < n; ++j) {
            double t1 = T(pos, j), t2 = T(pos + 1, j);
            T(pos, j) = cs * t1 + sn * t2;
            T(pos + 1, j) = -sn * t1 + cs * t2;
        }
        for (int i = 0; i < pos; ++i) {
            double t1 = T(i, pos), t2 = T(i, pos + 1);
            T(i, pos) = cs * t1 + sn * t2;
            T(i, pos + 1) = -sn * t1 + cs * t2;
        }
        for (int i = 0; i < n; ++i) {
            double z1 = Z(i, pos), z2 = Z(i, pos + 1);
            Z(i, pos) = cs * z1 + sn * z2;
            Z(i, pos + 1) = -sn * z1 + cs * z2;
        }
    };

    if (n2 == 2) standardize_block(j1);
    if (n1 == 2) standardize_block(j1 + n2);
    return true;
}

ReorderStats reorder_stable_subspace(DenseMatrix& T, DenseMatrix& Z) {
    int n = T.n;
    ReorderStats st;

    /* Bubble every block with Re(lambda) < 0 upward to the top-left */
    int target = 0;
    int pos = 0;
    while (pos < n) {
        int bsz = (pos + 1 < n && T(pos + 1, pos) != 0.0) ? 2 : 1;
        double real_part = (bsz == 2) ? 0.5 * (T(pos, pos) + T(pos + 1, pos + 1)) : T(pos, pos);
        if (real_part < 0.0) {
            int cur = pos;
            while (cur > target) {
                /* Identify the block immediately preceding cur */
                int prev_sz = (cur >= 2 && T(cur - 1, cur - 2) != 0.0) ? 2 : 1;
                int prev_pos = cur - prev_sz;
                if (!swap_adjacent_blocks(T, Z, prev_pos, prev_sz, bsz)) {
                    break;
                }
                st.n_swaps++;
                cur = prev_pos;
            }
            if (cur == target) {
                target += bsz;
            }
            pos += bsz;
        } else {
            pos += bsz;
        }
    }

    st.stable_dim = target;

    /* Verify strict quasi-triangular structure and count 1x1 / 2x2 blocks */
    int i = 0;
    while (i < n) {
        if (i + 1 < n && T(i + 1, i) != 0.0) {
            st.blocks_2x2++;
            if (i + 2 < n && T(i + 2, i + 1) != 0.0) {
                st.quasi_tri_ok = false;
            }
            i += 2;
        } else {
            st.blocks_1x1++;
            i += 1;
        }
    }
    return st;
}

double invariant_subspace_residual(const DenseMatrix& A, const DenseMatrix& Z, const DenseMatrix& T, int sdim) {
    if (sdim <= 0) return 0.0;
    int n = A.n;
    double err2 = 0.0;
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j < sdim; ++j) {
            double az = 0.0;
            for (int k = 0; k < n; ++k) az += A(i, k) * Z(k, j);
            double zt = 0.0;
            for (int k = 0; k < sdim; ++k) zt += Z(i, k) * T(k, j);
            double d = az - zt;
            err2 += d * d;
        }
    }
    return sqrt(err2) / dmax(A.frob_norm(), kEps);
}

} /* namespace schur */
