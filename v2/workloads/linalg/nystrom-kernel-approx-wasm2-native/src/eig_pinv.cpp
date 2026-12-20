#include "eig_pinv.hpp"
#include <math.h>

namespace nystrom {

SymFactorResult factor_symmetric_core(const DenseMatrix& W, double rel_tol, double reg_eps) {
    const size_t m = W.rows;
    DenseMatrix A(W);
    DenseMatrix V(m, m);
    for (size_t i = 0; i < m; ++i) V(i, i) = 1.0;

    double off_diag_scale = 0.0;
    for (size_t i = 0; i < m; ++i) off_diag_scale += A(i, i) * A(i, i);
    double floor_tol = 1.0e-26 * (off_diag_scale > 1.0 ? off_diag_scale : 1.0);

    int sweeps = 0;
    for (int sweep = 0; sweep < 48; ++sweep) {
        sweeps = sweep + 1;
        bool rotated = false;
        for (size_t p = 0; p < m; ++p) {
            for (size_t q = p + 1; q < m; ++q) {
                double apq = A(p, q);
                if (apq * apq <= floor_tol) continue;
                rotated = true;

                double app = A(p, p);
                double aqq = A(q, q);
                double tau = (aqq - app) / (2.0 * apq);
                double t = (tau >= 0.0)
                    ? 1.0 / (tau + sqrt(1.0 + tau * tau))
                    : -1.0 / (-tau + sqrt(1.0 + tau * tau));
                double c = 1.0 / sqrt(1.0 + t * t);
                double s = t * c;

                A(p, p) = app - t * apq;
                A(q, q) = aqq + t * apq;
                A(p, q) = 0.0;
                A(q, p) = 0.0;

                for (size_t r = 0; r < m; ++r) {
                    if (r == p || r == q) continue;
                    double arp = A(r, p);
                    double arq = A(r, q);
                    double nrp = c * arp - s * arq;
                    double nrq = s * arp + c * arq;
                    A(r, p) = nrp;
                    A(p, r) = nrp;
                    A(r, q) = nrq;
                    A(q, r) = nrq;
                }

                for (size_t r = 0; r < m; ++r) {
                    double vrp = V(r, p);
                    double vrq = V(r, q);
                    V(r, p) = c * vrp - s * vrq;
                    V(r, q) = s * vrp + c * vrq;
                }
            }
        }
        if (!rotated) break;
    }

    IndexVec order(m);
    DoubleVec raw_evals(m);
    for (size_t i = 0; i < m; ++i) {
        order[i] = i;
        raw_evals[i] = A(i, i);
    }
    for (size_t i = 0; i < m; ++i) {
        size_t best = i;
        for (size_t j = i + 1; j < m; ++j) {
            if (raw_evals[order[j]] > raw_evals[order[best]]) best = j;
        }
        if (best != i) {
            size_t tmp = order[i];
            order[i] = order[best];
            order[best] = tmp;
        }
    }

    SymFactorResult res;
    res.W_pinv = DenseMatrix(m, m);
    res.W_inv_sqrt = DenseMatrix(m, m);
    res.eigenvalues = DoubleVec(m);
    res.sweeps = sweeps;

    double lam_max = raw_evals[order[0]] > 0.0 ? raw_evals[order[0]] : 0.0;
    double cutoff = rel_tol * lam_max;

    for (size_t k = 0; k < m; ++k) {
        size_t col = order[k];
        double lam = raw_evals[col];
        res.eigenvalues[k] = lam;
        if (lam > cutoff) {
            res.kept_rank++;
            double inv_lam = 1.0 / (lam + reg_eps);
            double inv_sqrt = sqrt(inv_lam);
            for (size_t i = 0; i < m; ++i) {
                double vik = V(i, col);
                for (size_t j = 0; j < m; ++j) {
                    double vjk = V(j, col);
                    res.W_pinv(i, j) += vik * inv_lam * vjk;
                    res.W_inv_sqrt(i, j) += vik * inv_sqrt * vjk;
                }
            }
        }
    }
    return res;
}

bool cholesky_solve(const DenseMatrix& A, const DoubleVec& b, DoubleVec& x) {
    const size_t n = A.rows;
    DenseMatrix L(n, n);
    for (size_t i = 0; i < n; ++i) {
        for (size_t j = 0; j <= i; ++j) {
            double s = A(i, j);
            for (size_t k = 0; k < j; ++k) s -= L(i, k) * L(j, k);
            if (i == j) {
                if (s <= 1.0e-18) return false;
                L(i, j) = sqrt(s);
            } else {
                L(i, j) = s / L(j, j);
            }
        }
    }

    DoubleVec y(n);
    for (size_t i = 0; i < n; ++i) {
        double s = b[i];
        for (size_t k = 0; k < i; ++k) s -= L(i, k) * y[k];
        y[i] = s / L(i, i);
    }

    for (size_t ii = n; ii > 0; --ii) {
        size_t i = ii - 1;
        double s = y[i];
        for (size_t k = i + 1; k < n; ++k) s -= L(k, i) * x[k];
        x[i] = s / L(i, i);
    }
    return true;
}

} // namespace nystrom
