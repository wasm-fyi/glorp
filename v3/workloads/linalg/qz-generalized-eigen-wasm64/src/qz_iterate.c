#include "qz_types.h"

/*
 * Stage 2: Moler-Stewart Implicit Double-Shift QZ Bulge Chasing (LAPACK DHGEQZ)
 *
 * Reduces Hessenberg-triangular pencil (A, B) to Generalized Real Schur Form (S, T):
 *   - S is quasi-upper-triangular (1x1 real blocks and 2x2 complex-conjugate blocks)
 *   - T is upper triangular (with diagonalized positive diagonals on 2x2 blocks)
 *   - Q^T * A_orig * Z = S, Q^T * B_orig * Z = T
 */

/* Right Givens to zero M[row, c1] using M[row, c2], updating A, B, Z */
static void zero_entry_right(QzPencil *p, int c1, int c2, double val_left, double val_right,
                             int a_rows, int b_rows) {
    if (fabs(val_left) <= 1e-300) return;
    QzGivens g = qz_givens(val_right, -val_left);
    qz_apply_givens_right(p->B, p->n, c1, c2, 0, b_rows, g.c, g.s);
    qz_apply_givens_right(p->A, p->n, c1, c2, 0, a_rows, g.c, g.s);
    qz_apply_givens_right(p->Z, p->n, c1, c2, 0, p->n, g.c, g.s);
}

/* Deflate an infinite eigenvalue when B[m, m] ~= 0 inside active block [lo..hi]. */
static void deflate_infinite(QzPencil *p, int lo, int hi, int m) {
    int n = p->n;
    double *A = p->A;
    double *B = p->B;

    QZ_AT(B, n, m, m) = 0.0;
    for (int k = m; k < hi; k++) {
        /* Zero B[k+1, k+1] using B[k, k+1] via left Givens on rows (k, k+1) */
        double b12 = QZ_AT(B, n, k, k + 1);
        double b22 = QZ_AT(B, n, k + 1, k + 1);
        if (fabs(b22) > 1e-300) {
            QzGivens gl = qz_givens(b12, b22);
            qz_apply_givens_left(B, n, k, k + 1, k + 1, n, gl.c, gl.s);
            QZ_AT(B, n, k + 1, k + 1) = 0.0;
            int a_col_start = (k > lo) ? (k - 1) : lo;
            qz_apply_givens_left(A, n, k, k + 1, a_col_start, n, gl.c, gl.s);
            qz_apply_givens_right(p->Q, n, k, k + 1, 0, n, gl.c, gl.s);
        }

        /* Restore A upper Hessenberg by zeroing bulge A[k+1, k-1] if k > lo */
        if (k > lo) {
            double a_bulge = QZ_AT(A, n, k + 1, k - 1);
            double a_sub = QZ_AT(A, n, k + 1, k);
            if (fabs(a_bulge) > 1e-300) {
                int a_rows = (k + 2 < n) ? (k + 2) : n;
                zero_entry_right(p, k - 1, k, a_bulge, a_sub, a_rows, k);
                QZ_AT(A, n, k + 1, k - 1) = 0.0;
            }
        }
    }

    /* Now B[hi, hi] == 0 and B[hi, hi-1] == 0. Zero A[hi, hi-1] via right Givens on (hi-1, hi). */
    if (hi > lo) {
        double a_sub = QZ_AT(A, n, hi, hi - 1);
        double a_diag = QZ_AT(A, n, hi, hi);
        if (fabs(a_sub) > 1e-300) {
            zero_entry_right(p, hi - 1, hi, a_sub, a_diag, hi + 1, hi);
            QZ_AT(A, n, hi, hi - 1) = 0.0;
        }
    }
    p->deflations_inf++;
}

/* Standardize a converged 2x2 diagonal block at (k, k+1):
 * - If real generalized eigenvalues: triangularize to two 1x1 blocks.
 * - If complex conjugate pair: diagonalize B_22 with non-negative diagonals and record alpha_r +/- i*alpha_i, beta. */
static void standardize_2x2(QzPencil *p, int k) {
    int n = p->n;
    double *A = p->A;
    double *B = p->B;

    double a11 = QZ_AT(A, n, k, k),     a12 = QZ_AT(A, n, k, k + 1);
    double a21 = QZ_AT(A, n, k + 1, k), a22 = QZ_AT(A, n, k + 1, k + 1);
    double b11 = QZ_AT(B, n, k, k),     b12 = QZ_AT(B, n, k, k + 1);
    double b22 = QZ_AT(B, n, k + 1, k + 1);

    /* Ensure b11, b22 are non-negligible (near-zero handled earlier, guard anyway) */
    if (fabs(b11) < 1e-14 || fabs(b22) < 1e-14) {
        p->block_tag[k] = 0;
        p->block_tag[k + 1] = 0;
        p->alpha_r[k] = a11; p->alpha_i[k] = 0.0; p->beta[k] = b11;
        p->alpha_r[k + 1] = a22; p->alpha_i[k + 1] = 0.0; p->beta[k + 1] = b22;
        return;
    }

    /* Compute generalized eigenvalues of (A_22, B_22) via M = A_22 * B_22^{-1} */
    double m11 = a11 / b11;
    double m21 = a21 / b11;
    double m12 = (a12 - m11 * b12) / b22;
    double m22 = (a22 - m21 * b12) / b22;

    double half_tr = 0.5 * (m11 + m22);
    double half_diff = 0.5 * (m11 - m22);
    double disc = half_diff * half_diff + m12 * m21;

    if (disc >= 0.0) {
        /* Real generalized eigenvalues: split 2x2 block into two 1x1 blocks! */
        double sdisc = sqrt(disc);
        double lam1 = half_tr + ((half_diff >= 0.0) ? sdisc : -sdisc);

        /* Find right eigenvector z = [z0, z1]^T of (A_22 - lam1 * B_22) * z = 0 */
        double c11 = a11 - lam1 * b11;
        double c12 = a12 - lam1 * b12;
        double c21 = a21;
        double c22 = a22 - lam1 * b22;

        double r1n = fabs(c11) + fabs(c12);
        double r2n = fabs(c21) + fabs(c22);
        double z0, z1;
        if (r1n >= r2n) {
            z0 = c12; z1 = -c11;
        } else {
            z0 = c22; z1 = -c21;
        }

        /* Apply right Givens so Z_loc * e1 || [z0; z1] -> col k becomes eigenvector direction:
         * [col k, col k+1] * [c -s; s c] => col k' = c*col_k + s*col_{k+1}.
         * Pick (c, s) proportional to (z0, z1): qz_givens(z0, z1) gives c=z0/r, s=z1/r. */
        QzGivens gr = qz_givens(z0, z1);
        qz_apply_givens_right(A, n, k, k + 1, 0, k + 2, gr.c, gr.s);
        qz_apply_givens_right(B, n, k, k + 1, 0, k + 2, gr.c, gr.s);
        qz_apply_givens_right(p->Z, n, k, k + 1, 0, n, gr.c, gr.s);

        /* Now left Givens to annihilate the larger of A[k+1,k] or B[k+1,k] (both become 0!) */
        double va1 = QZ_AT(A, n, k, k), va2 = QZ_AT(A, n, k + 1, k);
        double vb1 = QZ_AT(B, n, k, k), vb2 = QZ_AT(B, n, k + 1, k);
        QzGivens gl = (fabs(va1) + fabs(va2) >= fabs(vb1) + fabs(vb2))
                          ? qz_givens(va1, va2)
                          : qz_givens(vb1, vb2);
        qz_apply_givens_left(A, n, k, k + 1, k, n, gl.c, gl.s);
        qz_apply_givens_left(B, n, k, k + 1, k, n, gl.c, gl.s);
        qz_apply_givens_right(p->Q, n, k, k + 1, 0, n, gl.c, gl.s);

        QZ_AT(A, n, k + 1, k) = 0.0;
        QZ_AT(B, n, k + 1, k) = 0.0;

        /* Normalize signs of B[k,k] and B[k+1,k+1] */
        p->block_tag[k] = 0;
        p->block_tag[k + 1] = 0;
        p->alpha_r[k] = QZ_AT(A, n, k, k);
        p->alpha_i[k] = 0.0;
        p->beta[k] = QZ_AT(B, n, k, k);
        p->alpha_r[k + 1] = QZ_AT(A, n, k + 1, k + 1);
        p->alpha_i[k + 1] = 0.0;
        p->beta[k + 1] = QZ_AT(B, n, k + 1, k + 1);
    } else {
        /* Complex conjugate pair: diagonalize B_22 via 2x2 SVD (U^T B_22 V = diag(s1, s2)) */
        double b00 = b11, b01 = b12, b10 = 0.0, b11_ = b22;
        /* Form B_22^T * B_22 = [g00 g01; g01 g11] and diagonalize with Jacobi rotation V */
        double g00 = b00 * b00;
        double g01 = b00 * b01;
        double g11 = b01 * b01 + b11_ * b11_;
        double c_r = 1.0, s_r = 0.0;
        if (fabs(g01) > 1e-15 * (g00 + g11)) {
            double tau = (g00 - g11) / (2.0 * g01);
            double t = ((tau >= 0.0) ? 1.0 : -1.0) / (fabs(tau) + sqrt(1.0 + tau * tau));
            c_r = 1.0 / sqrt(1.0 + t * t);
            s_r = t * c_r;
        }
        /* Apply right Givens V on columns (k, k+1) */
        qz_apply_givens_right(A, n, k, k + 1, 0, k + 2, c_r, s_r);
        qz_apply_givens_right(B, n, k, k + 1, 0, k + 2, c_r, s_r);
        qz_apply_givens_right(p->Z, n, k, k + 1, 0, n, c_r, s_r);

        /* Apply left Givens U^T to zero B[k+1, k], which simultaneously zeroes B[k, k+1] (orthogonal cols!) */
        QzGivens gl = qz_givens(QZ_AT(B, n, k, k), QZ_AT(B, n, k + 1, k));
        qz_apply_givens_left(A, n, k, k + 1, k, n, gl.c, gl.s);
        qz_apply_givens_left(B, n, k, k + 1, k, n, gl.c, gl.s);
        qz_apply_givens_right(p->Q, n, k, k + 1, 0, n, gl.c, gl.s);
        QZ_AT(B, n, k + 1, k) = 0.0;
        QZ_AT(B, n, k, k + 1) = 0.0;

        /* Ensure positive B diagonals by flipping row signs if negative */
        for (int r = k; r <= k + 1; r++) {
            if (QZ_AT(B, n, r, r) < 0.0) {
                for (int j = k; j < n; j++) {
                    QZ_AT(A, n, r, j) = -QZ_AT(A, n, r, j);
                    QZ_AT(B, n, r, j) = -QZ_AT(B, n, r, j);
                }
                for (int i = 0; i < n; i++) {
                    QZ_AT(p->Q, n, i, r) = -QZ_AT(p->Q, n, i, r);
                }
            }
        }

        /* Re-read diagonalized 2x2 block and extract (alpha_r +/- i*alpha_i, beta) */
        a11 = QZ_AT(A, n, k, k);     a12 = QZ_AT(A, n, k, k + 1);
        a21 = QZ_AT(A, n, k + 1, k); a22 = QZ_AT(A, n, k + 1, k + 1);
        b11 = QZ_AT(B, n, k, k);     b22 = QZ_AT(B, n, k + 1, k + 1);

        double m_11 = a11 / b11;
        double m_12 = a12 / b22;
        double m_21 = a21 / b11;
        double m_22 = a22 / b22;
        double wr = 0.5 * (m_11 + m_22);
        double d2 = 0.25 * (m_11 - m_22) * (m_11 - m_22) + m_12 * m_21;
        double wi = (d2 < 0.0) ? sqrt(-d2) : 0.0;
        double beta_scale = sqrt(b11 * b22);

        p->block_tag[k] = 1;
        p->block_tag[k + 1] = -1;
        p->alpha_r[k]     = wr * beta_scale;
        p->alpha_i[k]     = wi * beta_scale;
        p->beta[k]        = beta_scale;
        p->alpha_r[k + 1] = wr * beta_scale;
        p->alpha_i[k + 1] = -wi * beta_scale;
        p->beta[k + 1]    = beta_scale;
        p->complex_pairs++;
    }
}

void qz_schur_iterate(QzPencil *p) {
    int n = p->n;
    double *A = p->A;
    double *B = p->B;

    double anorm = qz_frobenius_norm(A, n);
    double bnorm = qz_frobenius_norm(B, n);
    const double eps = 2.220446049250313e-16;
    double tol_a = (anorm > 1e-12 ? anorm : 1.0) * eps * 32.0;
    double tol_b = (bnorm > 1e-12 ? bnorm : 1.0) * eps * 32.0;

    p->total_iters = 0;
    p->deflations_inf = 0;
    p->complex_pairs = 0;

    int hi = n - 1;
    int iter_block = 0;
    int max_iters = n * 45;

    while (hi >= 1 && p->total_iters < max_iters) {
        /* 1. Find bottom-most active sub-pencil [lo..hi] by scanning A subdiagonals */
        int lo = hi;
        while (lo > 0) {
            double sub = fabs(QZ_AT(A, n, lo, lo - 1));
            double scale = fabs(QZ_AT(A, n, lo - 1, lo - 1)) + fabs(QZ_AT(A, n, lo, lo));
            double thresh = (scale * eps * 16.0 > tol_a) ? (scale * eps * 16.0) : tol_a;
            if (sub <= thresh) {
                QZ_AT(A, n, lo, lo - 1) = 0.0;
                break;
            }
            lo--;
        }

        if (lo == hi) {
            /* 1x1 block converged at hi */
            hi--;
            iter_block = 0;
            continue;
        }

        /* 2. Check for zero diagonal of B inside [lo..hi] -> infinite eigenvalue deflation */
        int zero_b_idx = -1;
        for (int m = hi; m >= lo; m--) {
            if (fabs(QZ_AT(B, n, m, m)) <= tol_b) {
                zero_b_idx = m;
                break;
            }
        }
        if (zero_b_idx >= 0) {
            deflate_infinite(p, lo, hi, zero_b_idx);
            hi--;
            iter_block = 0;
            continue;
        }

        /* 3. If active block is 2x2, standardize/split it directly! */
        if (lo == hi - 1) {
            hi -= 2;
            iter_block = 0;
            continue;
        }

        /* 4. Implicit Francis Double-Shift QZ Step on [lo..hi] (size >= 3) */
        iter_block++;
        p->total_iters++;

        double tr, det;
        if (iter_block % 10 == 0) {
            /* Exceptional Wilkinson-like ad-hoc shift to break symmetry/cycling */
            double s = (fabs(QZ_AT(A, n, hi, hi - 1)) + fabs(QZ_AT(A, n, hi - 1, hi - 2)))
                       / (fabs(QZ_AT(B, n, hi, hi)) + 1e-12);
            tr = 1.5 * s;
            det = 0.5625 * s * s;
        } else {
            double a11 = QZ_AT(A, n, hi - 1, hi - 1);
            double a12 = QZ_AT(A, n, hi - 1, hi);
            double a21 = QZ_AT(A, n, hi, hi - 1);
            double a22 = QZ_AT(A, n, hi, hi);
            double b11 = QZ_AT(B, n, hi - 1, hi - 1);
            double b12 = QZ_AT(B, n, hi - 1, hi);
            double b22 = QZ_AT(B, n, hi, hi);
            double m11 = a11 / b11;
            double m21 = a21 / b11;
            double m12 = (a12 - m11 * b12) / b22;
            double m22 = (a22 - m21 * b12) / b22;
            tr = m11 + m22;
            det = m11 * m22 - m12 * m21;
        }

        /* Compute initial shift vector (x, y, z) = first col of (A*B^-1)^2 - tr*(A*B^-1) + det*I */
        double c00 = QZ_AT(A, n, lo, lo);
        double c01 = QZ_AT(A, n, lo, lo + 1);
        double c10 = QZ_AT(A, n, lo + 1, lo);
        double c11 = QZ_AT(A, n, lo + 1, lo + 1);
        double c21 = QZ_AT(A, n, lo + 2, lo + 1);
        double d00 = QZ_AT(B, n, lo, lo);
        double d01 = QZ_AT(B, n, lo, lo + 1);
        double d11 = QZ_AT(B, n, lo + 1, lo + 1);

        double n00 = c00 / d00;
        double n10 = c10 / d00;
        double n01 = (c01 - n00 * d01) / d11;
        double n11 = (c11 - n10 * d01) / d11;
        double n21 = c21 / d11;

        double x = n00 * n00 + n01 * n10 - tr * n00 + det;
        double y = n10 * (n00 + n11 - tr);
        double z = n10 * n21;

        /* Chase double-shift bulge from k = lo to hi - 2 */
        for (int k = lo; k <= hi - 2; k++) {
            double v1, v2, tau;
            if (k > lo) {
                x = QZ_AT(A, n, k, k - 1);
                y = QZ_AT(A, n, k + 1, k - 1);
                z = QZ_AT(A, n, k + 2, k - 1);
            }
            if (qz_house3_gen(x, y, z, &v1, &v2, &tau)) {
                int a_col_start = (k > lo) ? (k - 1) : lo;
                qz_apply_house3_left(A, n, k, a_col_start, n, v1, v2, tau);
                if (k > lo) {
                    QZ_AT(A, n, k + 1, k - 1) = 0.0;
                    QZ_AT(A, n, k + 2, k - 1) = 0.0;
                }
                qz_apply_house3_left(B, n, k, k, n, v1, v2, tau);
                qz_apply_house3_right(p->Q, n, k, 0, n, v1, v2, tau);
            }

            /* Restore B upper-triangular via 3 exact right Givens rotations:
             * 1) zero B[k+2, k] using B[k+2, k+1]
             * 2) zero B[k+2, k+1] using B[k+2, k+2]
             * 3) zero B[k+1, k] using B[k+1, k+1] */
            int a_rows = (k + 4 <= hi + 1) ? (k + 4) : (hi + 1);
            int b_rows = k + 3;

            zero_entry_right(p, k, k + 1, QZ_AT(B, n, k + 2, k), QZ_AT(B, n, k + 2, k + 1), a_rows, b_rows);
            QZ_AT(B, n, k + 2, k) = 0.0;

            zero_entry_right(p, k + 1, k + 2, QZ_AT(B, n, k + 2, k + 1), QZ_AT(B, n, k + 2, k + 2), a_rows, b_rows);
            QZ_AT(B, n, k + 2, k + 1) = 0.0;

            zero_entry_right(p, k, k + 1, QZ_AT(B, n, k + 1, k), QZ_AT(B, n, k + 1, k + 1), a_rows, k + 2);
            QZ_AT(B, n, k + 1, k) = 0.0;
        }

        /* Final tail step: annihilate A[hi, hi-2] via left Givens on (hi-1, hi), then restore B[hi, hi-1] = 0 */
        double a_tail_top = QZ_AT(A, n, hi - 1, hi - 2);
        double a_tail_bot = QZ_AT(A, n, hi, hi - 2);
        if (fabs(a_tail_bot) > 1e-300) {
            QzGivens gl = qz_givens(a_tail_top, a_tail_bot);
            qz_apply_givens_left(A, n, hi - 1, hi, hi - 2, n, gl.c, gl.s);
            QZ_AT(A, n, hi, hi - 2) = 0.0;
            qz_apply_givens_left(B, n, hi - 1, hi, hi - 1, n, gl.c, gl.s);
            qz_apply_givens_right(p->Q, n, hi - 1, hi, 0, n, gl.c, gl.s);
        }

        zero_entry_right(p, hi - 1, hi, QZ_AT(B, n, hi, hi - 1), QZ_AT(B, n, hi, hi), hi + 1, hi + 1);
        QZ_AT(B, n, hi, hi - 1) = 0.0;
    }

    /* Post-pass: walk diagonal blocks from top to bottom, standardizing 1x1 and 2x2 Schur blocks */
    int i = 0;
    while (i < n) {
        if (i + 1 < n && fabs(QZ_AT(A, n, i + 1, i)) > tol_a) {
            standardize_2x2(p, i);
            i += 2;
        } else {
            if (i + 1 < n) QZ_AT(A, n, i + 1, i) = 0.0;
            /* Ensure non-negative beta by flipping row sign if needed */
            if (QZ_AT(B, n, i, i) < 0.0) {
                for (int j = i; j < n; j++) {
                    QZ_AT(A, n, i, j) = -QZ_AT(A, n, i, j);
                    QZ_AT(B, n, i, j) = -QZ_AT(B, n, i, j);
                }
                for (int r = 0; r < n; r++) {
                    QZ_AT(p->Q, n, r, i) = -QZ_AT(p->Q, n, r, i);
                }
            }
            p->block_tag[i] = 0;
            p->alpha_r[i] = QZ_AT(A, n, i, i);
            p->alpha_i[i] = 0.0;
            p->beta[i] = QZ_AT(B, n, i, i);
            i++;
        }
    }
}
