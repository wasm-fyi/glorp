#include "woodbury.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

namespace smw {

static inline double abs_d(double v) { return v < 0.0 ? -v : v; }

bool DenseLU::factor(const double *a, size_t dim) {
    n = dim;
    memcpy(lu, a, n * n * sizeof(double));
    for (size_t i = 0; i < n; i++) piv[i] = static_cast<int32_t>(i);

    for (size_t k = 0; k < n; k++) {
        size_t p = k;
        double max_val = abs_d(lu[k * n + k]);
        for (size_t i = k + 1; i < n; i++) {
            double v = abs_d(lu[i * n + k]);
            if (v > max_val) {
                max_val = v;
                p = i;
            }
        }
        if (max_val < 1e-14) return false;

        if (p != k) {
            for (size_t j = 0; j < n; j++) {
                double tmp = lu[k * n + j];
                lu[k * n + j] = lu[p * n + j];
                lu[p * n + j] = tmp;
            }
            int32_t tp = piv[k];
            piv[k] = piv[p];
            piv[p] = tp;
        }

        double inv_diag = 1.0 / lu[k * n + k];
        for (size_t i = k + 1; i < n; i++) {
            double mult = lu[i * n + k] * inv_diag;
            lu[i * n + k] = mult;
            for (size_t j = k + 1; j < n; j++) {
                lu[i * n + j] -= mult * lu[k * n + j];
            }
        }
    }
    return true;
}

void DenseLU::solve_vec(const double *b, double *x) const {
    for (size_t i = 0; i < n; i++) {
        x[i] = b[piv[i]];
    }
    for (size_t i = 0; i < n; i++) {
        double sum = x[i];
        for (size_t j = 0; j < i; j++) {
            sum -= lu[i * n + j] * x[j];
        }
        x[i] = sum;
    }
    for (size_t ii = n; ii > 0; ii--) {
        size_t i = ii - 1;
        double sum = x[i];
        for (size_t j = i + 1; j < n; j++) {
            sum -= lu[i * n + j] * x[j];
        }
        x[i] = sum / lu[i * n + i];
    }
}

void DenseLU::invert(double *a_inv) const {
    double *col_b = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *col_x = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    for (size_t j = 0; j < n; j++) {
        memset(col_b, 0, n * sizeof(double));
        col_b[j] = 1.0;
        solve_vec(col_b, col_x);
        for (size_t i = 0; i < n; i++) {
            a_inv[i * n + j] = col_x[i];
        }
    }
    glorp_free(col_x);
    glorp_free(col_b);
}

bool woodbury_solve(
    const DenseLU &base_lu,
    const double *u,
    const double *c,
    const double *v,
    size_t k,
    const double *b,
    double *x)
{
    const size_t n = base_lu.n;
    double *z = static_cast<double *>(glorp_malloc(n * k * sizeof(double)));
    double *y0 = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *col_u = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *col_z = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *c_inv = static_cast<double *>(glorp_malloc(k * k * sizeof(double)));
    double *cap = static_cast<double *>(glorp_malloc(k * k * sizeof(double)));
    int32_t *cap_piv = static_cast<int32_t *>(glorp_malloc(k * sizeof(int32_t)));
    double *rhs_k = static_cast<double *>(glorp_malloc(k * sizeof(double)));
    double *w = static_cast<double *>(glorp_malloc(k * sizeof(double)));

    // 1. Solve A * y0 = b and A * Z = U
    base_lu.solve_vec(b, y0);
    for (size_t j = 0; j < k; j++) {
        for (size_t i = 0; i < n; i++) col_u[i] = u[i * k + j];
        base_lu.solve_vec(col_u, col_z);
        for (size_t i = 0; i < n; i++) z[i * k + j] = col_z[i];
    }

    // 2. Invert C (k x k) via DenseLU
    DenseLU c_lu{0, cap, cap_piv};
    if (!c_lu.factor(c, k)) return false;
    c_lu.invert(c_inv);

    // 3. Form capacitance matrix K = C^{-1} + V * Z
    for (size_t r = 0; r < k; r++) {
        for (size_t col = 0; col < k; col++) {
            double dot = 0.0;
            for (size_t i = 0; i < n; i++) {
                dot += v[r * n + i] * z[i * k + col];
            }
            cap[r * k + col] = c_inv[r * k + col] + dot;
        }
    }

    // 4. Form rhs_k = V * y0 and solve K * w = rhs_k
    for (size_t r = 0; r < k; r++) {
        double dot = 0.0;
        for (size_t i = 0; i < n; i++) dot += v[r * n + i] * y0[i];
        rhs_k[r] = dot;
    }

    DenseLU k_lu{0, cap, cap_piv};
    double *cap_copy = static_cast<double *>(glorp_malloc(k * k * sizeof(double)));
    memcpy(cap_copy, cap, k * k * sizeof(double));
    if (!k_lu.factor(cap_copy, k)) return false;
    k_lu.solve_vec(rhs_k, w);

    // 5. x = y0 - Z * w
    for (size_t i = 0; i < n; i++) {
        double adj = 0.0;
        for (size_t j = 0; j < k; j++) adj += z[i * k + j] * w[j];
        x[i] = y0[i] - adj;
    }

    return true;
}

bool sherman_morrison_update(
    double *a_inv,
    size_t n,
    const double *u,
    const double *v,
    double *work_au,
    double *work_va)
{
    // work_au = A_inv * u, work_va = v^T * A_inv
    for (size_t i = 0; i < n; i++) {
        double sum = 0.0;
        for (size_t j = 0; j < n; j++) sum += a_inv[i * n + j] * u[j];
        work_au[i] = sum;
    }
    for (size_t j = 0; j < n; j++) {
        double sum = 0.0;
        for (size_t i = 0; i < n; i++) sum += v[i] * a_inv[i * n + j];
        work_va[j] = sum;
    }
    double denom = 1.0;
    for (size_t i = 0; i < n; i++) denom += v[i] * work_au[i];
    if (abs_d(denom) < 1e-13) return false;
    double inv_denom = 1.0 / denom;

    for (size_t i = 0; i < n; i++) {
        double s = work_au[i] * inv_denom;
        for (size_t j = 0; j < n; j++) {
            a_inv[i * n + j] -= s * work_va[j];
        }
    }
    return true;
}

double perturbed_residual(
    const double *a,
    const double *u,
    const double *c,
    const double *v,
    size_t n,
    size_t k,
    const double *x,
    const double *b)
{
    double *vx = static_cast<double *>(glorp_malloc(k * sizeof(double)));
    double *cvx = static_cast<double *>(glorp_malloc(k * sizeof(double)));
    for (size_t r = 0; r < k; r++) {
        double s = 0.0;
        for (size_t j = 0; j < n; j++) s += v[r * n + j] * x[j];
        vx[r] = s;
    }
    for (size_t r = 0; r < k; r++) {
        double s = 0.0;
        for (size_t col = 0; col < k; col++) s += c[r * k + col] * vx[col];
        cvx[r] = s;
    }
    double err2 = 0.0;
    double b2 = 0.0;
    for (size_t i = 0; i < n; i++) {
        double ax = 0.0;
        for (size_t j = 0; j < n; j++) ax += a[i * n + j] * x[j];
        double ucvx = 0.0;
        for (size_t r = 0; r < k; r++) ucvx += u[i * k + r] * cvx[r];
        double r_i = (ax + ucvx) - b[i];
        err2 += r_i * r_i;
        b2 += b[i] * b[i];
    }
    return sqrt(err2 / (b2 > 0.0 ? b2 : 1.0));
}

} // namespace smw
