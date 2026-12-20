module linalg;

import mem;
import math_rng;

// C = A (m x k) * B (k x n), row-major
fn void matmul(double* a, double* b, double* c, usz m, usz k, usz n) {
    for (usz i = 0; i < m; i++) {
        for (usz j = 0; j < n; j++) {
            double s = 0.0;
            for (usz p = 0; p < k; p++) {
                s += a[i * k + p] * b[p * n + j];
            }
            c[i * n + j] = s;
        }
    }
}

// C = A^T (k x m)^T = (m x k) * B (k x n) -> A is k x m, so A^T is m x k
fn void matmul_tn(double* a, double* b, double* c, usz k, usz m, usz n) {
    for (usz i = 0; i < m; i++) {
        for (usz j = 0; j < n; j++) {
            double s = 0.0;
            for (usz p = 0; p < k; p++) {
                s += a[p * m + i] * b[p * n + j];
            }
            c[i * n + j] = s;
        }
    }
}

// Thin two-pass Modified Gram-Schmidt QR in-place on Q (rows x cols, row-major): Q <- orthonormal(Q).
fn void qr_orthonormalize(double* q, usz rows, usz cols) {
    for (usz k = 0; k < cols; k++) {
        for (int pass = 0; pass < 2; pass++) {
            for (usz j = 0; j < k; j++) {
                double dot = 0.0;
                for (usz i = 0; i < rows; i++) {
                    dot += q[i * cols + j] * q[i * cols + k];
                }
                for (usz i = 0; i < rows; i++) {
                    q[i * cols + k] -= dot * q[i * cols + j];
                }
            }
        }
        double nrm2 = 0.0;
        for (usz i = 0; i < rows; i++) {
            double v = q[i * cols + k];
            nrm2 += v * v;
        }
        double nrm = math_rng::sqrt_d(nrm2);
        if (nrm > 1.0e-30) {
            double inv = 1.0 / nrm;
            for (usz i = 0; i < rows; i++) {
                q[i * cols + k] *= inv;
            }
        }
    }
}

// One-sided Jacobi SVD on wide matrix B (l x n, with l <= n):
// Computes B^T (n x l) = V (n x l) * diag(S) * U_t^T (l x l), so B = U_t * diag(S) * V^T.
fn int jacobi_svd_wide(double* b, usz l, usz n, double* u_t, double* s, double* v) {
    usz mark = mem::arena_mark();
    double* w = mem::alloc_doubles(n * l);
    double* q = mem::alloc_doubles(l * l);
    double* norms = mem::alloc_doubles(l);
    usz* order = mem::alloc_indices(l);

    for (usz i = 0; i < l; i++) {
        for (usz j = 0; j < n; j++) {
            w[j * l + i] = b[i * n + j];
        }
        q[i * l + i] = 1.0;
    }

    double frob2 = 0.0;
    for (usz i = 0; i < n * l; i++) frob2 += w[i] * w[i];
    double col_floor = 1.0e-30 * (frob2 > 1.0 ? frob2 : 1.0);

    int sweeps = 0;
    for (int sweep = 0; sweep < 48; sweep++) {
        sweeps = sweep + 1;
        bool rotated = false;
        for (usz p = 0; p < l; p++) {
            for (usz q_col = p + 1; q_col < l; q_col++) {
                double app = 0.0;
                double aqq = 0.0;
                double apq = 0.0;
                for (usz i = 0; i < n; i++) {
                    double wp = w[i * l + p];
                    double wq = w[i * l + q_col];
                    app += wp * wp;
                    aqq += wq * wq;
                    apq += wp * wq;
                }
                if (app <= col_floor || aqq <= col_floor) continue;
                if (apq * apq <= 1.0e-28 * app * aqq) continue;
                rotated = true;

                double tau = (aqq - app) / (2.0 * apq);
                double t = (tau >= 0.0)
                    ? 1.0 / (tau + math_rng::sqrt_d(1.0 + tau * tau))
                    : -1.0 / (-tau + math_rng::sqrt_d(1.0 + tau * tau));
                double c = 1.0 / math_rng::sqrt_d(1.0 + t * t);
                double sn = t * c;

                for (usz i = 0; i < n; i++) {
                    double wp = w[i * l + p];
                    double wq = w[i * l + q_col];
                    w[i * l + p] = c * wp - sn * wq;
                    w[i * l + q_col] = sn * wp + c * wq;
                }
                for (usz i = 0; i < l; i++) {
                    double qp = q[i * l + p];
                    double qq = q[i * l + q_col];
                    q[i * l + p] = c * qp - sn * qq;
                    q[i * l + q_col] = sn * qp + c * qq;
                }
            }
        }
        if (!rotated) break;
    }

    for (usz j = 0; j < l; j++) {
        double ss = 0.0;
        for (usz i = 0; i < n; i++) {
            double val = w[i * l + j];
            ss += val * val;
        }
        norms[j] = math_rng::sqrt_d(ss);
        order[j] = j;
    }
    for (usz i = 0; i < l; i++) {
        usz best = i;
        for (usz j = i + 1; j < l; j++) {
            if (norms[order[j]] > norms[order[best]]) best = j;
        }
        if (best != i) {
            usz tmp = order[i];
            order[i] = order[best];
            order[best] = tmp;
        }
    }

    for (usz j = 0; j < l; j++) {
        usz col = order[j];
        double sig = norms[col];
        s[j] = sig;
        if (sig > 1.0e-15) {
            double inv = 1.0 / sig;
            for (usz i = 0; i < n; i++) {
                v[i * l + j] = w[i * l + col] * inv;
            }
        } else {
            for (usz i = 0; i < n; i++) v[i * l + j] = 0.0;
        }
        for (usz i = 0; i < l; i++) {
            u_t[i * l + j] = q[i * l + col];
        }
    }

    mem::arena_restore(mark);
    return sweeps;
}
