#include "coint.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

Matrix mat_alloc(int r, int c) {
    double *p = (double *)glorp_calloc((size_t)(r * c), sizeof(double));
    return Matrix{r, c, p};
}

void mat_zero(Matrix &m) {
    memset(m.data, 0, (size_t)(m.rows * m.cols) * sizeof(double));
}

/* Computes Out = scale * X^T * Y using Wasm 3.0 `f64x2.relaxed_madd`. */
void mat_xt_y(const Matrix &X, const Matrix &Y, Matrix &Out, double scale) {
    int T = X.rows;
    int m = X.cols;
    int n = Y.cols;
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < n; j++) {
            v128_t acc = wasm_f64x2_splat(0.0);
            int t = 0;
            for (; t + 1 < T; t += 2) {
                v128_t vx = wasm_f64x2_make(X.at(t, i), X.at(t + 1, i));
                v128_t vy = wasm_f64x2_make(Y.at(t, j), Y.at(t + 1, j));
                acc = wasm_f64x2_relaxed_madd(vx, vy, acc);
            }
            double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            if (t < T) {
                sum += X.at(t, i) * Y.at(t, j);
            }
            Out.at(i, j) = sum * scale;
        }
    }
}

/* Computes Out = A * B using Wasm 3.0 `f64x2.relaxed_madd`. */
void mat_mul(const Matrix &A, const Matrix &B, Matrix &Out) {
    int m = A.rows;
    int k_dim = A.cols;
    int n = B.cols;
    for (int i = 0; i < m; i++) {
        for (int j = 0; j < n; j++) {
            v128_t acc = wasm_f64x2_splat(0.0);
            int k = 0;
            for (; k + 1 < k_dim; k += 2) {
                v128_t va = wasm_f64x2_make(A.at(i, k), A.at(i, k + 1));
                v128_t vb = wasm_f64x2_make(B.at(k, j), B.at(k + 1, j));
                acc = wasm_f64x2_relaxed_madd(va, vb, acc);
            }
            double sum = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1);
            if (k < k_dim) {
                sum += A.at(i, k) * B.at(k, j);
            }
            Out.at(i, j) = sum;
        }
    }
}

bool cholesky_decomp(const Matrix &A, Matrix &L) {
    int n = A.rows;
    mat_zero(L);
    for (int i = 0; i < n; i++) {
        for (int j = 0; j <= i; j++) {
            double sum = A.at(i, j);
            for (int k = 0; k < j; k++) {
                sum -= L.at(i, k) * L.at(j, k);
            }
            if (i == j) {
                if (sum <= 1e-13) sum = 1e-13;
                L.at(i, j) = sqrt(sum);
            } else {
                L.at(i, j) = sum / L.at(j, j);
            }
        }
    }
    return true;
}

bool invert_spd_from_chol(const Matrix &L, Matrix &Inv) {
    int n = L.rows;
    Matrix Linv = mat_alloc(n, n);
    for (int i = 0; i < n; i++) {
        Linv.at(i, i) = 1.0 / L.at(i, i);
        for (int j = i + 1; j < n; j++) {
            double s = 0.0;
            for (int k = i; k < j; k++) {
                s -= L.at(j, k) * Linv.at(k, i);
            }
            Linv.at(j, i) = s / L.at(j, j);
        }
    }
    /* Inv = Linv^T * Linv */
    mat_xt_y(Linv, Linv, Inv, 1.0);
    return true;
}

void jacobi_eigen_sym(const Matrix &A_in, double *evals_desc, Matrix &evecs) {
    int n = A_in.rows;
    Matrix A = mat_alloc(n, n);
    memcpy(A.data, A_in.data, (size_t)(n * n) * sizeof(double));
    mat_zero(evecs);
    for (int i = 0; i < n; i++) evecs.at(i, i) = 1.0;

    for (int sweep = 0; sweep < 48; sweep++) {
        double max_off = 0.0;
        int p = 0, q = 1;
        for (int i = 0; i < n; i++) {
            for (int j = i + 1; j < n; j++) {
                double v = fabs(A.at(i, j));
                if (v > max_off) {
                    max_off = v;
                    p = i;
                    q = j;
                }
            }
        }
        if (max_off < 1e-12) break;

        double app = A.at(p, p);
        double aqq = A.at(q, q);
        double apq = A.at(p, q);
        double tau = (aqq - app) / (2.0 * apq);
        double t = (tau >= 0.0)
            ? (1.0 / (tau + sqrt(1.0 + tau * tau)))
            : (-1.0 / (-tau + sqrt(1.0 + tau * tau)));
        double c = 1.0 / sqrt(1.0 + t * t);
        double s = t * c;

        A.at(p, p) = app - t * apq;
        A.at(q, q) = aqq + t * apq;
        A.at(p, q) = 0.0;
        A.at(q, p) = 0.0;

        for (int r = 0; r < n; r++) {
            if (r == p || r == q) continue;
            double arp = A.at(r, p);
            double arq = A.at(r, q);
            double nrp = c * arp - s * arq;
            double nrq = s * arp + c * arq;
            A.at(r, p) = nrp; A.at(p, r) = nrp;
            A.at(r, q) = nrq; A.at(q, r) = nrq;
        }

        for (int r = 0; r < n; r++) {
            double vp = evecs.at(r, p);
            double vq = evecs.at(r, q);
            evecs.at(r, p) = c * vp - s * vq;
            evecs.at(r, q) = s * vp + c * vq;
        }
    }

    int perm[MAX_ASSETS];
    for (int i = 0; i < n; i++) {
        evals_desc[i] = A.at(i, i);
        perm[i] = i;
    }
    for (int i = 0; i < n; i++) {
        for (int j = i + 1; j < n; j++) {
            if (evals_desc[j] > evals_desc[i]) {
                double tmp = evals_desc[i];
                evals_desc[i] = evals_desc[j];
                evals_desc[j] = tmp;
                int tp = perm[i];
                perm[i] = perm[j];
                perm[j] = tp;
            }
        }
    }
    Matrix sorted = mat_alloc(n, n);
    for (int i = 0; i < n; i++) {
        for (int r = 0; r < n; r++) {
            sorted.at(r, i) = evecs.at(r, perm[i]);
        }
    }
    memcpy(evecs.data, sorted.data, (size_t)(n * n) * sizeof(double));
}

bool inv_sqrt_spd(const Matrix &A, Matrix &InvSqrt) {
    int n = A.rows;
    double evals[MAX_ASSETS];
    Matrix V = mat_alloc(n, n);
    jacobi_eigen_sym(A, evals, V);

    Matrix D = mat_alloc(n, n);
    for (int i = 0; i < n; i++) {
        double ev = evals[i] > 1e-11 ? evals[i] : 1e-11;
        D.at(i, i) = 1.0 / sqrt(ev);
    }
    Matrix VD = mat_alloc(n, n);
    mat_mul(V, D, VD);
    /* InvSqrt = V * D * V^T */
    for (int i = 0; i < n; i++) {
        for (int j = 0; j < n; j++) {
            double s = 0.0;
            for (int k = 0; k < n; k++) {
                s += VD.at(i, k) * V.at(j, k);
            }
            InvSqrt.at(i, j) = s;
        }
    }
    return true;
}

bool solve_ols(const Matrix &X, const double *y, double *beta_out, double *resid_out, double *se_beta0_out) {
    int T = X.rows;
    int p = X.cols;
    Matrix XtX = mat_alloc(p, p);
    mat_xt_y(X, X, XtX, 1.0);
    for (int i = 0; i < p; i++) XtX.at(i, i) += 1e-11;

    Matrix L = mat_alloc(p, p);
    if (!cholesky_decomp(XtX, L)) return false;

    Matrix XtX_inv = mat_alloc(p, p);
    invert_spd_from_chol(L, XtX_inv);

    double xty[16] = {0};
    for (int j = 0; j < p; j++) {
        double s = 0.0;
        for (int t = 0; t < T; t++) {
            s += X.at(t, j) * y[t];
        }
        xty[j] = s;
    }

    for (int i = 0; i < p; i++) {
        double s = 0.0;
        for (int j = 0; j < p; j++) {
            s += XtX_inv.at(i, j) * xty[j];
        }
        beta_out[i] = s;
    }

    double rss = 0.0;
    for (int t = 0; t < T; t++) {
        double pred = 0.0;
        for (int j = 0; j < p; j++) {
            pred += X.at(t, j) * beta_out[j];
        }
        double r = y[t] - pred;
        if (resid_out) resid_out[t] = r;
        rss += r * r;
    }

    if (se_beta0_out) {
        int df = (T > p) ? (T - p) : 1;
        double sigma2 = rss / (double)df;
        double var0 = sigma2 * XtX_inv.at(0, 0);
        *se_beta0_out = sqrt(var0 > 1e-18 ? var0 : 1e-18);
    }
    return true;
}
