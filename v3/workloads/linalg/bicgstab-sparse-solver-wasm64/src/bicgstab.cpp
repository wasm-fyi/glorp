#include "bicgstab.hpp"
#include <math.h>

namespace bicg {

SolveReport solve_bicgstab(
    const CsrMatrix& a,
    const Ilu0Precond* precond,
    const double* b,
    double* x,
    uint32_t max_iters,
    double tol
) {
    const uint32_t n = a.n;
    SolveReport rep;

    // 6 Krylov vectors: r, r_hat, p, v, s, t (+ preconditioned p_hat, s_hat)
    double* r = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* r_hat = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* p = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* v = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* s = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* t = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* p_hat = static_cast<double*>(glorp_malloc(sizeof(double) * n));
    double* s_hat = static_cast<double*>(glorp_malloc(sizeof(double) * n));

    const double norm_b = vec_norm2(n, b);
    const double norm_b_safe = norm_b > 1e-30 ? norm_b : 1.0;

    // r = b - A * x
    a.matvec(x, v);
    for (uint32_t i = 0; i < n; ++i) {
        r[i] = b[i] - v[i];
        r_hat[i] = r[i];
        p[i] = 0.0;
        v[i] = 0.0;
    }

    double norm_r = vec_norm2(n, r);
    rep.rel_residual = norm_r / norm_b_safe;
    if (rep.rel_residual <= tol) {
        rep.converged = true;
        return rep;
    }

    double rho_prev = 1.0;
    double alpha = 1.0;
    double omega = 1.0;

    for (uint32_t iter = 1; iter <= max_iters; ++iter) {
        const double rho = vec_dot(n, r_hat, r);
        if (fabs(rho) < 1e-30 * norm_r * norm_b_safe) {
            // Shadow residual breakdown: reset r_hat = r and restart Krylov directions
            for (uint32_t i = 0; i < n; ++i) {
                r_hat[i] = r[i];
                p[i] = 0.0;
                v[i] = 0.0;
            }
            rho_prev = 1.0;
            alpha = 1.0;
            omega = 1.0;
            rep.restarts++;
            continue;
        }

        if (iter == 1) {
            for (uint32_t i = 0; i < n; ++i) p[i] = r[i];
        } else {
            const double beta = (rho / rho_prev) * (alpha / omega);
            for (uint32_t i = 0; i < n; ++i) {
                p[i] = r[i] + beta * (p[i] - omega * v[i]);
            }
        }

        if (precond) {
            precond->solve(p, p_hat);
        } else {
            for (uint32_t i = 0; i < n; ++i) p_hat[i] = p[i];
        }

        a.matvec(p_hat, v);
        const double r_hat_v = vec_dot(n, r_hat, v);
        if (fabs(r_hat_v) < 1e-35) {
            rep.restarts++;
            for (uint32_t i = 0; i < n; ++i) {
                r_hat[i] = r[i];
                p[i] = r[i];
            }
            rho_prev = vec_dot(n, r_hat, r);
            continue;
        }

        alpha = rho / r_hat_v;
        for (uint32_t i = 0; i < n; ++i) {
            s[i] = r[i] - alpha * v[i];
        }

        const double norm_s = vec_norm2(n, s);
        if (norm_s / norm_b_safe <= tol) {
            for (uint32_t i = 0; i < n; ++i) {
                x[i] += alpha * p_hat[i];
            }
            rep.iters = iter;
            a.matvec(x, t);
            for (uint32_t i = 0; i < n; ++i) r[i] = b[i] - t[i];
            rep.rel_residual = vec_norm2(n, r) / norm_b_safe;
            rep.converged = rep.rel_residual <= tol * 10.0;
            return rep;
        }

        if (precond) {
            precond->solve(s, s_hat);
        } else {
            for (uint32_t i = 0; i < n; ++i) s_hat[i] = s[i];
        }

        a.matvec(s_hat, t);
        const double tt = vec_dot(n, t, t);
        if (tt < 1e-35) {
            omega = 0.0;
        } else {
            omega = vec_dot(n, t, s) / tt;
        }

        for (uint32_t i = 0; i < n; ++i) {
            x[i] += alpha * p_hat[i] + omega * s_hat[i];
            r[i] = s[i] - omega * t[i];
        }

        norm_r = vec_norm2(n, r);
        rep.iters = iter;
        rep.rel_residual = norm_r / norm_b_safe;
        if (rep.rel_residual <= tol) {
            a.matvec(x, t);
            for (uint32_t i = 0; i < n; ++i) r[i] = b[i] - t[i];
            rep.rel_residual = vec_norm2(n, r) / norm_b_safe;
            if (rep.rel_residual <= tol * 10.0) {
                rep.converged = true;
                return rep;
            }
        }

        if (fabs(omega) < 1e-30) {
            for (uint32_t i = 0; i < n; ++i) {
                r_hat[i] = r[i];
                p[i] = 0.0;
                v[i] = 0.0;
            }
            rho_prev = 1.0;
            alpha = 1.0;
            omega = 1.0;
            rep.restarts++;
        } else {
            rho_prev = rho;
        }
    }

    return rep;
}

} // namespace bicg
