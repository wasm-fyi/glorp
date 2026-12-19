#include "gp.h"

static const double SQRT5 = 2.23606797749978969641;
static const double LOG_2PI = 1.83787706640934548356;

double gp_matern52(const double *a, const double *b, int dim, double ls, double sig_var) {
    double sum_sq = 0.0;
    double inv_ls2 = 1.0 / (ls * ls);
    for (int d = 0; d < dim; ++d) {
        double diff = a[d] - b[d];
        sum_sq += diff * diff * inv_ls2;
    }
    double r = sqrt(sum_sq);
    double sr = SQRT5 * r;
    return sig_var * (1.0 + sr + (5.0 / 3.0) * sum_sq) * exp(-sr);
}

static int cholesky_decompose(double *L, int n) {
    for (int i = 0; i < n; ++i) {
        for (int j = 0; j <= i; ++j) {
            double sum = L[i * n + j];
            for (int k = 0; k < j; ++k) {
                sum -= L[i * n + k] * L[j * n + k];
            }
            if (i == j) {
                if (sum <= 1e-12) return 0;
                L[i * n + j] = sqrt(sum);
            } else {
                L[i * n + j] = sum / L[j * n + j];
            }
        }
        for (int j = i + 1; j < n; ++j) {
            L[i * n + j] = 0.0;
        }
    }
    return 1;
}

int gp_fit(GpModel *gp) {
    int n = gp->n_obs;
    if (n <= 0) return 0;

    // Standardize y_obs to zero mean, unit variance
    double mean = 0.0;
    for (int i = 0; i < n; ++i) mean += gp->y_obs[i];
    mean /= (double)n;
    double var = 0.0;
    for (int i = 0; i < n; ++i) {
        double d = gp->y_obs[i] - mean;
        var += d * d;
    }
    double std_y = (n > 1) ? sqrt(var / (double)(n - 1)) : 1.0;
    if (std_y < 1e-8) std_y = 1.0;
    gp->y_mean = mean;
    gp->y_std = std_y;

    double y_norm[BO_MAX_OBS];
    for (int i = 0; i < n; ++i) {
        y_norm[i] = (gp->y_obs[i] - mean) / std_y;
    }

    double jitters[4] = { 1e-8, 1e-6, 1e-4, 1e-2 };
    int ok = 0;
    for (int attempt = 0; attempt < 4; ++attempt) {
        double diag_noise = gp->noise_var + jitters[attempt];
        for (int i = 0; i < n; ++i) {
            for (int j = 0; j <= i; ++j) {
                double kij = gp_matern52(
                    &gp->x_obs[i * gp->dim],
                    &gp->x_obs[j * gp->dim],
                    gp->dim,
                    gp->lengthscale,
                    gp->signal_var
                );
                if (i == j) kij += diag_noise;
                gp->chol_L[i * n + j] = kij;
                gp->chol_L[j * n + i] = kij;
            }
        }
        if (cholesky_decompose(gp->chol_L, n)) {
            ok = 1;
            break;
        }
    }
    if (!ok) return 0;

    // Forward solve: L * v = y_norm
    double v[BO_MAX_OBS];
    for (int i = 0; i < n; ++i) {
        double s = y_norm[i];
        for (int k = 0; k < i; ++k) {
            s -= gp->chol_L[i * n + k] * v[k];
        }
        v[i] = s / gp->chol_L[i * n + i];
    }

    // Backward solve: L^T * alpha = v
    for (int i = n - 1; i >= 0; --i) {
        double s = v[i];
        for (int k = i + 1; k < n; ++k) {
            s -= gp->chol_L[k * n + i] * gp->alpha[k];
        }
        gp->alpha[i] = s / gp->chol_L[i * n + i];
    }

    // Log marginal likelihood: -0.5 * y^T alpha - sum(log L_ii) - 0.5 n log(2pi)
    double quad = 0.0;
    double logdet = 0.0;
    for (int i = 0; i < n; ++i) {
        quad += y_norm[i] * gp->alpha[i];
        logdet += log(gp->chol_L[i * n + i]);
    }
    gp->lml = -0.5 * quad - logdet - 0.5 * (double)n * LOG_2PI;
    return 1;
}

void gp_tune_hyperparams(GpModel *gp) {
    static const double ls_grid[7] = { 0.12, 0.20, 0.30, 0.45, 0.65, 0.90, 1.25 };
    static const double sv_grid[4] = { 0.4, 0.8, 1.2, 2.0 };

    double best_lml = -1e30;
    double best_ls = 0.35;
    double best_sv = 1.0;

    for (int li = 0; li < 7; ++li) {
        for (int si = 0; si < 4; ++si) {
            gp->lengthscale = ls_grid[li];
            gp->signal_var = sv_grid[si];
            if (gp_fit(gp) && gp->lml > best_lml) {
                best_lml = gp->lml;
                best_ls = ls_grid[li];
                best_sv = sv_grid[si];
            }
        }
    }

    // Local golden-ratio refinement around best lengthscale
    double lo = best_ls * 0.72;
    double hi = best_ls * 1.38;
    gp->signal_var = best_sv;
    for (int step = 0; step < 6; ++step) {
        double m1 = lo + (hi - lo) * 0.38196601125;
        double m2 = lo + (hi - lo) * 0.61803398875;
        gp->lengthscale = m1;
        double f1 = gp_fit(gp) ? gp->lml : -1e30;
        gp->lengthscale = m2;
        double f2 = gp_fit(gp) ? gp->lml : -1e30;
        if (f1 > f2) {
            hi = m2;
            if (f1 > best_lml) {
                best_lml = f1;
                best_ls = m1;
            }
        } else {
            lo = m1;
            if (f2 > best_lml) {
                best_lml = f2;
                best_ls = m2;
            }
        }
    }

    gp->lengthscale = best_ls;
    gp->signal_var = best_sv;
    gp_fit(gp);
}

void gp_predict(const GpModel *gp, const double *x, double *out_mean, double *out_std) {
    int n = gp->n_obs;
    double k_star[BO_MAX_OBS];
    double mean_norm = 0.0;
    for (int i = 0; i < n; ++i) {
        double k = gp_matern52(&gp->x_obs[i * gp->dim], x, gp->dim, gp->lengthscale, gp->signal_var);
        k_star[i] = k;
        mean_norm += k * gp->alpha[i];
    }

    // Solve L * v = k_star
    double v_norm2 = 0.0;
    double v[BO_MAX_OBS];
    for (int i = 0; i < n; ++i) {
        double s = k_star[i];
        for (int k = 0; k < i; ++k) {
            s -= gp->chol_L[i * n + k] * v[k];
        }
        double vi = s / gp->chol_L[i * n + i];
        v[i] = vi;
        v_norm2 += vi * vi;
    }

    double var_norm = gp->signal_var - v_norm2;
    if (var_norm < 1e-12) var_norm = 1e-12;

    *out_mean = gp->y_mean + gp->y_std * mean_norm;
    *out_std = gp->y_std * sqrt(var_norm);
}
