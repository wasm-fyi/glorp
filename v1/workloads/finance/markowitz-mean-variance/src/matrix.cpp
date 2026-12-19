#include "matrix.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <string.h>

namespace markowitz {

void SymMatrix::alloc(size_t dim) {
    n = dim;
    data = static_cast<double *>(glorp_calloc(dim * dim, sizeof(double)));
}

double dot(const double *a, const double *b, size_t n) {
    double s = 0.0;
    for (size_t i = 0; i < n; ++i) {
        s += a[i] * b[i];
    }
    return s;
}

void matvec(const SymMatrix &A, const double *x, double *y) {
    const size_t n = A.n;
    for (size_t i = 0; i < n; ++i) {
        const double *row = A.data + i * n;
        double acc = 0.0;
        for (size_t j = 0; j < n; ++j) {
            acc += row[j] * x[j];
        }
        y[i] = acc;
    }
}

double quad_form(const SymMatrix &A, const double *x) {
    const size_t n = A.n;
    double total = 0.0;
    for (size_t i = 0; i < n; ++i) {
        const double *row = A.data + i * n;
        double row_sum = 0.0;
        for (size_t j = 0; j < n; ++j) {
            row_sum += row[j] * x[j];
        }
        total += x[i] * row_sum;
    }
    return total;
}

double estimate_ledoit_wolf_cov(const ReturnPanel &panel, SymMatrix &cov_out) {
    const size_t T = panel.T;
    const size_t N = panel.N;
    cov_out.alloc(N);

    double *mu_daily = static_cast<double *>(glorp_calloc(N, sizeof(double)));
    for (size_t t = 0; t < T; ++t) {
        const double *r = panel.returns + t * N;
        for (size_t i = 0; i < N; ++i) {
            mu_daily[i] += r[i];
        }
    }
    const double invT = 1.0 / static_cast<double>(T);
    for (size_t i = 0; i < N; ++i) {
        mu_daily[i] *= invT;
        panel.mean_ann[i] = mu_daily[i] * 252.0;
    }

    // Sample covariance S = (1 / T) * sum_t (r_t - mu)(r_t - mu)^T
    double *S = static_cast<double *>(glorp_calloc(N * N, sizeof(double)));
    for (size_t t = 0; t < T; ++t) {
        const double *r = panel.returns + t * N;
        for (size_t i = 0; i < N; ++i) {
            const double di = r[i] - mu_daily[i];
            for (size_t j = i; j < N; ++j) {
                S[i * N + j] += di * (r[j] - mu_daily[j]);
            }
        }
    }
    for (size_t i = 0; i < N; ++i) {
        for (size_t j = i; j < N; ++j) {
            S[i * N + j] *= invT;
            S[j * N + i] = S[i * N + j];
        }
    }

    // Standard deviations and average pairwise correlation r_bar
    double *std_dev = static_cast<double *>(glorp_calloc(N, sizeof(double)));
    for (size_t i = 0; i < N; ++i) {
        double v = S[i * N + i];
        std_dev[i] = sqrt(v > 1e-14 ? v : 1e-14);
    }

    double sum_corr = 0.0;
    size_t pairs = 0;
    for (size_t i = 0; i < N; ++i) {
        for (size_t j = i + 1; j < N; ++j) {
            sum_corr += S[i * N + j] / (std_dev[i] * std_dev[j]);
            ++pairs;
        }
    }
    const double r_bar = pairs > 0 ? sum_corr / static_cast<double>(pairs) : 0.0;

    // Constant-correlation shrinkage target F
    double *F = static_cast<double *>(glorp_calloc(N * N, sizeof(double)));
    for (size_t i = 0; i < N; ++i) {
        F[i * N + i] = S[i * N + i];
        for (size_t j = i + 1; j < N; ++j) {
            double val = r_bar * std_dev[i] * std_dev[j];
            F[i * N + j] = val;
            F[j * N + i] = val;
        }
    }

    // Ledoit-Wolf (2004) asymptotic variance estimators pi_hat and rho_hat
    double pi_hat = 0.0;
    double *theta_ii_ij = static_cast<double *>(glorp_calloc(N * N, sizeof(double)));
    double *theta_jj_ij = static_cast<double *>(glorp_calloc(N * N, sizeof(double)));

    for (size_t t = 0; t < T; ++t) {
        const double *r = panel.returns + t * N;
        for (size_t i = 0; i < N; ++i) {
            const double di = r[i] - mu_daily[i];
            const double vi_err = di * di - S[i * N + i];
            for (size_t j = 0; j < N; ++j) {
                const double dj = r[j] - mu_daily[j];
                const double cij_err = di * dj - S[i * N + j];
                pi_hat += cij_err * cij_err;
                theta_ii_ij[i * N + j] += vi_err * cij_err;
                theta_jj_ij[i * N + j] += (dj * dj - S[j * N + j]) * cij_err;
            }
        }
    }
    pi_hat *= invT;

    double rho_hat = 0.0;
    for (size_t i = 0; i < N; ++i) {
        rho_hat += theta_ii_ij[i * N + i] * invT;
        for (size_t j = 0; j < N; ++j) {
            if (i == j) continue;
            double t_ii = theta_ii_ij[i * N + j] * invT;
            double t_jj = theta_jj_ij[i * N + j] * invT;
            rho_hat += 0.5 * r_bar * (
                (std_dev[j] / std_dev[i]) * t_ii +
                (std_dev[i] / std_dev[j]) * t_jj
            );
        }
    }

    double gamma_hat = 0.0;
    for (size_t i = 0; i < N; ++i) {
        for (size_t j = 0; j < N; ++j) {
            double d = F[i * N + j] - S[i * N + j];
            gamma_hat += d * d;
        }
    }

    double kappa = gamma_hat > 1e-18 ? (pi_hat - rho_hat) / gamma_hat : 0.0;
    double delta = kappa / static_cast<double>(T);
    if (delta < 0.0) delta = 0.0;
    if (delta > 1.0) delta = 1.0;

    // Combine and annualize by 252 trading days
    for (size_t i = 0; i < N; ++i) {
        for (size_t j = 0; j < N; ++j) {
            cov_out.at(i, j) = 252.0 * (delta * F[i * N + j] + (1.0 - delta) * S[i * N + j]);
        }
        // Subtle Tikhonov floor for strict positive definiteness
        cov_out.at(i, i) += 1e-8;
    }

    return delta;
}

bool solve_linear_system(size_t m, double *K, const double *rhs, double *sol) {
    if (m == 0 || m > MAX_KKT) return false;

    double A[MAX_KKT][MAX_KKT];
    double b[MAX_KKT];
    for (size_t i = 0; i < m; ++i) {
        b[i] = rhs[i];
        for (size_t j = 0; j < m; ++j) {
            A[i][j] = K[i * m + j];
        }
    }

    for (size_t col = 0; col < m; ++col) {
        size_t piv = col;
        double max_val = fabs(A[col][col]);
        for (size_t row = col + 1; row < m; ++row) {
            double v = fabs(A[row][col]);
            if (v > max_val) {
                max_val = v;
                piv = row;
            }
        }
        if (max_val < 1e-14) {
            return false;
        }
        if (piv != col) {
            for (size_t j = col; j < m; ++j) {
                double tmp = A[col][j];
                A[col][j] = A[piv][j];
                A[piv][j] = tmp;
            }
            double tmpb = b[col];
            b[col] = b[piv];
            b[piv] = tmpb;
        }

        const double inv_piv = 1.0 / A[col][col];
        for (size_t row = col + 1; row < m; ++row) {
            const double factor = A[row][col] * inv_piv;
            if (factor == 0.0) continue;
            A[row][col] = 0.0;
            for (size_t j = col + 1; j < m; ++j) {
                A[row][j] -= factor * A[col][j];
            }
            b[row] -= factor * b[col];
        }
    }

    for (size_t i = m; i-- > 0;) {
        double sum = b[i];
        for (size_t j = i + 1; j < m; ++j) {
            sum -= A[i][j] * sol[j];
        }
        sol[i] = sum / A[i][i];
    }
    return true;
}

} // namespace markowitz
