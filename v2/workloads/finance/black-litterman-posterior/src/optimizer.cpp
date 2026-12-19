#include "optimizer.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace glorp::bl {

// Exact Euclidean projection onto the box-constrained simplex:
//   min 0.5 ||w - v||^2   s.t.  sum_i w_i = 1,  lo_i <= w_i <= hi_i
void project_box_simplex(const double *v, const double *lo, const double *hi, int n, double *out) {
    double min_lam = v[0] - hi[0];
    double max_lam = v[0] - lo[0];
    for (int i = 1; i < n; i++) {
        double a = v[i] - hi[i];
        double b = v[i] - lo[i];
        if (a < min_lam) min_lam = a;
        if (b > max_lam) max_lam = b;
    }

    for (int iter = 0; iter < 64; iter++) {
        double mid = 0.5 * (min_lam + max_lam);
        double sum = 0.0;
        for (int i = 0; i < n; i++) {
            double w = v[i] - mid;
            if (w < lo[i]) w = lo[i];
            if (w > hi[i]) w = hi[i];
            sum += w;
        }
        if (sum > 1.0) {
            min_lam = mid;
        } else {
            max_lam = mid;
        }
    }

    double lam = 0.5 * (min_lam + max_lam);
    for (int i = 0; i < n; i++) {
        double w = v[i] - lam;
        if (w < lo[i]) w = lo[i];
        if (w > hi[i]) w = hi[i];
        out[i] = w;
    }
}

PortfolioAnalytics optimize_constrained_mvo(
    const Matrix &sigma_bl,
    const double *er,
    const double *w_mkt,
    double delta,
    double w_min,
    double w_max,
    double turnover_l2_pen
) {
    const int n = sigma_bl.rows;
    PortfolioAnalytics out{};
    out.weights = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    out.risk_contrib = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));

    double *lo = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    double *hi = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    double *y = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    double *w_prev = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    double *grad = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    double *cand = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    double *sig_y = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));

    for (int i = 0; i < n; i++) {
        lo[i] = w_min;
        hi[i] = w_max;
    }
    project_box_simplex(w_mkt, lo, hi, n, out.weights);
    for (int i = 0; i < n; i++) {
        y[i] = out.weights[i];
        w_prev[i] = out.weights[i];
    }

    // Estimate Lipschitz constant L via Gershgorin bound of (delta * Sigma_BL + pen * I)
    double lip = 0.0;
    for (int i = 0; i < n; i++) {
        double row_abs = 0.0;
        for (int j = 0; j < n; j++) {
            row_abs += fabs(sigma_bl.at(i, j));
        }
        double g_bound = delta * row_abs + turnover_l2_pen;
        if (g_bound > lip) lip = g_bound;
    }
    double step = 1.0 / (lip > 1e-6 ? lip : 1.0);

    // FISTA accelerated projected gradient on convex MVO objective
    double t = 1.0;
    int iters = 0;
    for (int iter = 0; iter < 350; iter++) {
        iters = iter + 1;
        mat_vec_mul(sigma_bl, y, sig_y);
        for (int i = 0; i < n; i++) {
            grad[i] = delta * sig_y[i] - er[i] + turnover_l2_pen * (y[i] - w_mkt[i]);
            cand[i] = y[i] - step * grad[i];
        }
        project_box_simplex(cand, lo, hi, n, out.weights);

        double diff_norm2 = 0.0;
        for (int i = 0; i < n; i++) {
            double d = out.weights[i] - w_prev[i];
            diff_norm2 += d * d;
        }
        if (iter > 10 && diff_norm2 < 1e-18) {
            break;
        }

        double t_next = 0.5 * (1.0 + sqrt(1.0 + 4.0 * t * t));
        double beta = (t - 1.0) / t_next;
        for (int i = 0; i < n; i++) {
            y[i] = out.weights[i] + beta * (out.weights[i] - w_prev[i]);
            w_prev[i] = out.weights[i];
        }
        t = t_next;
    }
    out.iters_used = iters;

    // Risk & attribution analytics
    double *sig_w = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    mat_vec_mul(sigma_bl, out.weights, sig_w);
    double var_p = vec_dot(out.weights, sig_w, n);
    out.ex_ante_vol = var_p > 0.0 ? sqrt(var_p) : 0.0;
    out.expected_return = vec_dot(out.weights, er, n);
    out.sharpe_ratio = out.ex_ante_vol > 1e-12 ? (out.expected_return / out.ex_ante_vol) : 0.0;

    double rc_sum = 0.0;
    for (int i = 0; i < n; i++) {
        out.risk_contrib[i] = out.ex_ante_vol > 1e-12 ? (out.weights[i] * sig_w[i] / out.ex_ante_vol) : 0.0;
        rc_sum += out.risk_contrib[i];
    }
    out.euler_residual = fabs(rc_sum - out.ex_ante_vol);

    double *active = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    for (int i = 0; i < n; i++) active[i] = out.weights[i] - w_mkt[i];
    double *sig_act = static_cast<double *>(glorp_malloc(static_cast<size_t>(n) * sizeof(double)));
    mat_vec_mul(sigma_bl, active, sig_act);
    double te2 = vec_dot(active, sig_act, n);
    out.tracking_error = te2 > 0.0 ? sqrt(te2) : 0.0;
    double active_ret = vec_dot(active, er, n);
    out.info_ratio = out.tracking_error > 1e-12 ? (active_ret / out.tracking_error) : 0.0;

    return out;
}

} // namespace glorp::bl
