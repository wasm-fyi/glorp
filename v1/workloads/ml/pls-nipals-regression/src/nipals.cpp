#include "nipals.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace pls {

void PlsModel::release() {
    glorp_free(x_mean);
    glorp_free(x_std);
    glorp_free(y_mean);
    glorp_free(y_std);
    glorp_free(r2_x);
    glorp_free(r2_y);
    glorp_free(vip);
    w_weights.release();
    p_loadings.release();
    q_loadings.release();
    t_scores.release();
    b_coef.release();
    x_mean = x_std = y_mean = y_std = r2_x = r2_y = vip = nullptr;
}

static bool invert_square_matrix(const Matrix &a, Matrix &inv_out) {
    uint32_t n = a.rows;
    Matrix aug = Matrix::create(n, 2u * n);
    if (!aug.data) return false;

    for (uint32_t i = 0; i < n; i++) {
        for (uint32_t j = 0; j < n; j++) {
            aug(i, j) = a(i, j);
            aug(i, n + j) = (i == j) ? 1.0 : 0.0;
        }
    }

    for (uint32_t col = 0; col < n; col++) {
        uint32_t piv = col;
        double max_v = fabs(aug(col, col));
        for (uint32_t r = col + 1; r < n; r++) {
            double v = fabs(aug(r, col));
            if (v > max_v) {
                max_v = v;
                piv = r;
            }
        }
        if (max_v < 1e-14) {
            aug.release();
            return false;
        }
        if (piv != col) {
            for (uint32_t j = 0; j < 2u * n; j++) {
                double tmp = aug(col, j);
                aug(col, j) = aug(piv, j);
                aug(piv, j) = tmp;
            }
        }
        double inv_d = 1.0 / aug(col, col);
        for (uint32_t j = 0; j < 2u * n; j++) aug(col, j) *= inv_d;
        for (uint32_t r = 0; r < n; r++) {
            if (r == col) continue;
            double f = aug(r, col);
            if (f == 0.0) continue;
            for (uint32_t j = 0; j < 2u * n; j++) {
                aug(r, j) -= f * aug(col, j);
            }
        }
    }

    for (uint32_t i = 0; i < n; i++) {
        for (uint32_t j = 0; j < n; j++) {
            inv_out(i, j) = aug(i, n + j);
        }
    }
    aug.release();
    return true;
}

bool fit_pls2_nipals(const Matrix &x_raw, const Matrix &y_raw, uint32_t n_components,
                     uint32_t max_iter, double tol, PlsModel &out) {
    uint32_t n = x_raw.rows;
    uint32_t p = x_raw.cols;
    uint32_t q = y_raw.cols;
    if (y_raw.rows != n || n_components == 0 || n_components > p) return false;

    out.n_features = p;
    out.n_targets = q;
    out.n_components = n_components;
    out.x_mean = static_cast<double *>(glorp_calloc(p, sizeof(double)));
    out.x_std = static_cast<double *>(glorp_calloc(p, sizeof(double)));
    out.y_mean = static_cast<double *>(glorp_calloc(q, sizeof(double)));
    out.y_std = static_cast<double *>(glorp_calloc(q, sizeof(double)));
    out.r2_x = static_cast<double *>(glorp_calloc(n_components, sizeof(double)));
    out.r2_y = static_cast<double *>(glorp_calloc(n_components, sizeof(double)));
    out.vip = static_cast<double *>(glorp_calloc(p, sizeof(double)));

    out.w_weights = Matrix::create(p, n_components);
    out.p_loadings = Matrix::create(p, n_components);
    out.q_loadings = Matrix::create(q, n_components);
    out.t_scores = Matrix::create(n, n_components);
    out.b_coef = Matrix::create(p, q);

    Matrix x = Matrix::create(n, p);
    Matrix y = Matrix::create(n, q);
    double *u = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *t = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *t_old = static_cast<double *>(glorp_malloc(n * sizeof(double)));
    double *w = static_cast<double *>(glorp_malloc(p * sizeof(double)));
    double *p_vec = static_cast<double *>(glorp_malloc(p * sizeof(double)));
    double *q_vec = static_cast<double *>(glorp_malloc(q * sizeof(double)));

    if (!out.x_mean || !out.x_std || !out.y_mean || !out.y_std || !out.r2_x ||
        !out.r2_y || !out.vip || !out.w_weights.data || !out.p_loadings.data ||
        !out.q_loadings.data || !out.t_scores.data || !out.b_coef.data ||
        !x.data || !y.data || !u || !t || !t_old || !w || !p_vec || !q_vec) {
        return false;
    }

    x.copy_from(x_raw);
    y.copy_from(y_raw);
    standardize_fit_transform(x, out.x_mean, out.x_std);
    standardize_fit_transform(y, out.y_mean, out.y_std);

    double ss_x0 = 0.0, ss_y0 = 0.0;
    for (uint32_t i = 0; i < n * p; i++) ss_x0 += x.data[i] * x.data[i];
    for (uint32_t i = 0; i < n * q; i++) ss_y0 += y.data[i] * y.data[i];

    for (uint32_t a = 0; a < n_components; a++) {
        /* Initialize u to column of Y with largest variance */
        uint32_t best_col = 0;
        double best_var = -1.0;
        for (uint32_t j = 0; j < q; j++) {
            double v = 0.0;
            for (uint32_t i = 0; i < n; i++) v += y(i, j) * y(i, j);
            if (v > best_var) {
                best_var = v;
                best_col = j;
            }
        }
        for (uint32_t i = 0; i < n; i++) {
            u[i] = y(i, best_col);
            t_old[i] = 0.0;
        }

        for (uint32_t iter = 0; iter < max_iter; iter++) {
            /* 1. w = X^T u / ||X^T u|| */
            for (uint32_t j = 0; j < p; j++) {
                double s = 0.0;
                for (uint32_t i = 0; i < n; i++) s += x(i, j) * u[i];
                w[j] = s;
            }
            double wn = norm2(w, p);
            if (wn < 1e-14) break;
            double inv_wn = 1.0 / wn;
            for (uint32_t j = 0; j < p; j++) w[j] *= inv_wn;

            /* 2. t = X w */
            for (uint32_t i = 0; i < n; i++) {
                t[i] = dot(&x(i, 0), w, p);
            }

            /* Check convergence of t */
            double diff_sq = 0.0;
            for (uint32_t i = 0; i < n; i++) {
                double d = t[i] - t_old[i];
                diff_sq += d * d;
                t_old[i] = t[i];
            }
            if (iter > 0 && sqrt(diff_sq) < tol) break;

            /* 3. q_vec = Y^T t / (t^T t) */
            double tt = dot(t, t, n);
            if (tt < 1e-14) break;
            double inv_tt = 1.0 / tt;
            for (uint32_t j = 0; j < q; j++) {
                double s = 0.0;
                for (uint32_t i = 0; i < n; i++) s += y(i, j) * t[i];
                q_vec[j] = s * inv_tt;
            }

            /* 4. u = Y q_vec / (q_vec^T q_vec) */
            double qq = dot(q_vec, q_vec, q);
            if (qq < 1e-14) break;
            double inv_qq = 1.0 / qq;
            for (uint32_t i = 0; i < n; i++) {
                u[i] = dot(&y(i, 0), q_vec, q) * inv_qq;
            }
        }

        /* Compute final X-loadings p_vec = X^T t / (t^T t) and Y-loadings q_vec */
        double tt = dot(t, t, n);
        if (tt < 1e-14) tt = 1e-14;
        double inv_tt = 1.0 / tt;

        for (uint32_t j = 0; j < p; j++) {
            double s = 0.0;
            for (uint32_t i = 0; i < n; i++) s += x(i, j) * t[i];
            p_vec[j] = s * inv_tt;
        }
        for (uint32_t j = 0; j < q; j++) {
            double s = 0.0;
            for (uint32_t i = 0; i < n; i++) s += y(i, j) * t[i];
            q_vec[j] = s * inv_tt;
        }

        /* Store component vectors */
        for (uint32_t i = 0; i < n; i++) out.t_scores(i, a) = t[i];
        for (uint32_t j = 0; j < p; j++) {
            out.w_weights(j, a) = w[j];
            out.p_loadings(j, a) = p_vec[j];
        }
        for (uint32_t j = 0; j < q; j++) {
            out.q_loadings(j, a) = q_vec[j];
        }

        /* Outer-product deflation: X <- X - t p^T, Y <- Y - t q^T */
        double ss_x_comp = 0.0, ss_y_comp = 0.0;
        for (uint32_t i = 0; i < n; i++) {
            double ti = t[i];
            for (uint32_t j = 0; j < p; j++) {
                double delta = ti * p_vec[j];
                x(i, j) -= delta;
                ss_x_comp += delta * delta;
            }
            for (uint32_t j = 0; j < q; j++) {
                double delta = ti * q_vec[j];
                y(i, j) -= delta;
                ss_y_comp += delta * delta;
            }
        }
        out.r2_x[a] = ss_x_comp / ss_x0;
        out.r2_y[a] = ss_y_comp / ss_y0;
    }

    /* Compute regression matrix B = W (P^T W)^{-1} Q^T */
    Matrix ptw = Matrix::create(n_components, n_components);
    Matrix ptw_inv = Matrix::create(n_components, n_components);
    Matrix r_mat = Matrix::create(p, n_components);
    if (!ptw.data || !ptw_inv.data || !r_mat.data) return false;

    for (uint32_t i = 0; i < n_components; i++) {
        for (uint32_t j = 0; j < n_components; j++) {
            double s = 0.0;
            for (uint32_t k = 0; k < p; k++) s += out.p_loadings(k, i) * out.w_weights(k, j);
            ptw(i, j) = s;
        }
    }

    if (!invert_square_matrix(ptw, ptw_inv)) return false;

    for (uint32_t i = 0; i < p; i++) {
        for (uint32_t j = 0; j < n_components; j++) {
            double s = 0.0;
            for (uint32_t k = 0; k < n_components; k++) {
                s += out.w_weights(i, k) * ptw_inv(k, j);
            }
            r_mat(i, j) = s;
        }
    }

    for (uint32_t i = 0; i < p; i++) {
        for (uint32_t j = 0; j < q; j++) {
            double s = 0.0;
            for (uint32_t k = 0; k < n_components; k++) {
                s += r_mat(i, k) * out.q_loadings(j, k);
            }
            out.b_coef(i, j) = s;
        }
    }

    /* Compute Variable Importance in Projection (VIP) */
    double total_r2y = 0.0;
    for (uint32_t a = 0; a < n_components; a++) total_r2y += out.r2_y[a];
    if (total_r2y < 1e-14) total_r2y = 1.0;
    for (uint32_t j = 0; j < p; j++) {
        double acc = 0.0;
        for (uint32_t a = 0; a < n_components; a++) {
            double wja = out.w_weights(j, a);
            acc += out.r2_y[a] * (wja * wja);
        }
        out.vip[j] = sqrt(static_cast<double>(p) * acc / total_r2y);
    }

    ptw.release();
    ptw_inv.release();
    r_mat.release();
    x.release();
    y.release();
    glorp_free(u);
    glorp_free(t);
    glorp_free(t_old);
    glorp_free(w);
    glorp_free(p_vec);
    glorp_free(q_vec);
    return true;
}

void predict_pls2(const PlsModel &model, const Matrix &x_new, Matrix &y_pred) {
    uint32_t n = x_new.rows;
    uint32_t p = model.n_features;
    uint32_t q = model.n_targets;

    for (uint32_t i = 0; i < n; i++) {
        for (uint32_t t = 0; t < q; t++) {
            double z_y = 0.0;
            for (uint32_t j = 0; j < p; j++) {
                double z_x = (x_new(i, j) - model.x_mean[j]) / model.x_std[j];
                z_y += z_x * model.b_coef(j, t);
            }
            y_pred(i, t) = z_y * model.y_std[t] + model.y_mean[t];
        }
    }
}

double compute_rmse(const Matrix &y_true, const Matrix &y_pred) {
    uint32_t total = y_true.rows * y_true.cols;
    double sse = 0.0;
    for (uint32_t i = 0; i < total; i++) {
        double d = y_true.data[i] - y_pred.data[i];
        sse += d * d;
    }
    return sqrt(sse / static_cast<double>(total));
}

void cross_validate_pls2(const Matrix &x_raw, const Matrix &y_raw, uint32_t n_components,
                         uint32_t n_folds, double *rmsecv_out) {
    uint32_t n = x_raw.rows;
    uint32_t p = x_raw.cols;
    uint32_t q = y_raw.cols;

    for (uint32_t a = 0; a < n_components; a++) rmsecv_out[a] = 0.0;

    for (uint32_t fold = 0; fold < n_folds; fold++) {
        uint32_t val_count = 0;
        for (uint32_t i = 0; i < n; i++) {
            if ((i % n_folds) == fold) val_count++;
        }
        uint32_t tr_count = n - val_count;

        Matrix x_tr = Matrix::create(tr_count, p);
        Matrix y_tr = Matrix::create(tr_count, q);
        Matrix x_va = Matrix::create(val_count, p);
        Matrix y_va = Matrix::create(val_count, q);
        Matrix y_pr = Matrix::create(val_count, q);

        uint32_t ti = 0, vi = 0;
        for (uint32_t i = 0; i < n; i++) {
            if ((i % n_folds) == fold) {
                for (uint32_t j = 0; j < p; j++) x_va(vi, j) = x_raw(i, j);
                for (uint32_t j = 0; j < q; j++) y_va(vi, j) = y_raw(i, j);
                vi++;
            } else {
                for (uint32_t j = 0; j < p; j++) x_tr(ti, j) = x_raw(i, j);
                for (uint32_t j = 0; j < q; j++) y_tr(ti, j) = y_raw(i, j);
                ti++;
            }
        }

        for (uint32_t a = 1; a <= n_components; a++) {
            PlsModel m;
            if (fit_pls2_nipals(x_tr, y_tr, a, 200u, 1e-10, m)) {
                predict_pls2(m, x_va, y_pr);
                double err = compute_rmse(y_va, y_pr);
                rmsecv_out[a - 1] += err * err * static_cast<double>(val_count * q);
                m.release();
            }
        }

        x_tr.release();
        y_tr.release();
        x_va.release();
        y_va.release();
        y_pr.release();
    }

    double total_elems = static_cast<double>(n * q);
    for (uint32_t a = 0; a < n_components; a++) {
        rmsecv_out[a] = sqrt(rmsecv_out[a] / total_elems);
    }
}

} // namespace pls
