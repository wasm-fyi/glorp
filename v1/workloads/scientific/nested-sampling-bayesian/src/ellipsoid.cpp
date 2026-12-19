#include "ellipsoid.hpp"
#include "glorp_shim.h"
#include <math.h>

namespace ns {

bool Ellipsoid::contains(const double* x) const {
    double diff[MAX_DIM];
    for (int i = 0; i < dim; i++) diff[i] = x[i] - center[i];
    return mahalanobis_sq_from_cholesky(dim, L, diff) <= radius_sq;
}

void Ellipsoid::sample_uniform(Rng& rng, double* out) const {
    double unit_pt[MAX_DIM];
    double disp[MAX_DIM];
    rng.uniform_unit_ball(dim, unit_pt);
    cholesky_mul_vec(dim, L, unit_pt, disp);
    for (int i = 0; i < dim; i++) {
        out[i] = center[i] + radius * disp[i];
    }
}

static void fit_single_ellipsoid(
    int d, const double* pts, const int* indices, int count,
    double min_vol, double enlarge, Ellipsoid& ell
) {
    ell.dim = d;
    ell.count = count;

    // Gather subset into local contiguous buffer on heap
    double* sub = static_cast<double*>(glorp_malloc(static_cast<size_t>(count * d) * sizeof(double)));
    for (int i = 0; i < count; i++) {
        const double* src = pts + indices[i] * d;
        for (int j = 0; j < d; j++) sub[i * d + j] = src[j];
    }

    compute_mean_cov(count, d, sub, ell.center, ell.cov);
    cholesky_decomp(d, ell.cov, ell.L);

    double max_m2 = 0.0;
    double diff[MAX_DIM];
    for (int i = 0; i < count; i++) {
        const double* p = sub + i * d;
        for (int j = 0; j < d; j++) diff[j] = p[j] - ell.center[j];
        double m2 = mahalanobis_sq_from_cholesky(d, ell.L, diff);
        if (m2 > max_m2) max_m2 = m2;
    }
    if (max_m2 < 1e-8) max_m2 = 1e-8;

    double log_c_ball = log_unit_ball_volume(d);
    double log_det = cholesky_log_det(d, ell.L);
    double log_v_tight = log_c_ball + 0.5 * log_det + 0.5 * static_cast<double>(d) * log(max_m2);

    // Enforce minimum volume = min_vol * enlarge so ellipsoids don't under-cover sparse clusters
    double target_min_vol = min_vol * enlarge;
    double log_target_min = (target_min_vol > 1e-300) ? log(target_min_vol) : -690.0;
    double log_v = log_v_tight + log(enlarge);
    if (log_v < log_target_min) {
        log_v = log_target_min;
    }

    double log_scale_r = (log_v - log_c_ball - 0.5 * log_det) / static_cast<double>(d);
    ell.radius = exp(log_scale_r);
    ell.radius_sq = ell.radius * ell.radius;
    ell.log_volume = log_v;
    ell.volume = exp(log_v < 50.0 ? log_v : 50.0);
    ell.min_expected_vol = min_vol;

    glorp_free(sub);
}

static bool split_indices_kmeans(
    int d, const double* pts, const int* indices, int count,
    const Ellipsoid& parent, int* left_idx, int& left_n, int* right_idx, int& right_n
) {
    if (count < 2 * (d + 2)) return false;

    double v_max[MAX_DIM];
    double eigvals[MAX_DIM];
    symmetric_dominant_eigenvector(d, parent.cov, v_max, eigvals);

    double proj_min = 1e30, proj_max = -1e30;
    double mu1[MAX_DIM], mu2[MAX_DIM];
    double std_dom = sqrt(eigvals[0] > 1e-12 ? eigvals[0] : 1e-12);
    for (int j = 0; j < d; j++) {
        mu1[j] = parent.center[j] - 0.5 * std_dom * v_max[j];
        mu2[j] = parent.center[j] + 0.5 * std_dom * v_max[j];
    }
    (void)proj_min;
    (void)proj_max;

    // 8 iterations of 2-means clustering using parent covariance metric or Euclidean
    for (int it = 0; it < 8; it++) {
        left_n = 0;
        right_n = 0;
        for (int i = 0; i < count; i++) {
            const double* p = pts + indices[i] * d;
            double d1 = 0.0, d2 = 0.0;
            for (int j = 0; j < d; j++) {
                double a = p[j] - mu1[j];
                double b = p[j] - mu2[j];
                d1 += a * a;
                d2 += b * b;
            }
            if (d1 <= d2) {
                left_idx[left_n++] = indices[i];
            } else {
                right_idx[right_n++] = indices[i];
            }
        }
        if (left_n < d + 2 || right_n < d + 2) return false;
        for (int j = 0; j < d; j++) { mu1[j] = 0.0; mu2[j] = 0.0; }
        for (int i = 0; i < left_n; i++) {
            const double* p = pts + left_idx[i] * d;
            for (int j = 0; j < d; j++) mu1[j] += p[j];
        }
        for (int i = 0; i < right_n; i++) {
            const double* p = pts + right_idx[i] * d;
            for (int j = 0; j < d; j++) mu2[j] += p[j];
        }
        for (int j = 0; j < d; j++) {
            mu1[j] /= static_cast<double>(left_n);
            mu2[j] /= static_cast<double>(right_n);
        }
    }
    return (left_n >= d + 2 && right_n >= d + 2);
}

struct BuildNode {
    int* indices;
    int count;
    Ellipsoid ell;
};

void MultiEllipsoidPool::build(int d, int n, const double* pts, double expected_prior_vol, double enlarge) {
    dim = d;
    enlarge_factor = enlarge;
    num_ellipsoids = 0;
    total_volume = 0.0;

    BuildNode stack[MAX_ELLIPSOIDS];
    int stack_top = 0;

    int* root_idx = static_cast<int*>(glorp_malloc(static_cast<size_t>(n) * sizeof(int)));
    for (int i = 0; i < n; i++) root_idx[i] = i;

    stack[0].indices = root_idx;
    stack[0].count = n;
    fit_single_ellipsoid(d, pts, root_idx, n, expected_prior_vol, enlarge, stack[0].ell);
    stack_top = 1;

    while (stack_top > 0) {
        BuildNode cur = stack[--stack_top];
        bool can_split = (num_ellipsoids + stack_top + 2 <= MAX_ELLIPSOIDS) && (cur.count >= 2 * (d + 3));
        bool accepted_split = false;

        if (can_split) {
            int* left_idx = static_cast<int*>(glorp_malloc(static_cast<size_t>(cur.count) * sizeof(int)));
            int* right_idx = static_cast<int*>(glorp_malloc(static_cast<size_t>(cur.count) * sizeof(int)));
            int left_n = 0, right_n = 0;

            if (split_indices_kmeans(d, pts, cur.indices, cur.count, cur.ell, left_idx, left_n, right_idx, right_n)) {
                double frac_l = static_cast<double>(left_n) / static_cast<double>(cur.count);
                double frac_r = static_cast<double>(right_n) / static_cast<double>(cur.count);
                Ellipsoid ell_l, ell_r;
                fit_single_ellipsoid(d, pts, left_idx, left_n, cur.ell.min_expected_vol * frac_l, enlarge, ell_l);
                fit_single_ellipsoid(d, pts, right_idx, right_n, cur.ell.min_expected_vol * frac_r, enlarge, ell_r);

                // Accept split if combined volume shrinks meaningfully OR parent was much larger than expected prior volume
                double sum_v = ell_l.volume + ell_r.volume;
                if (sum_v < 0.85 * cur.ell.volume || cur.ell.volume > 2.5 * cur.ell.min_expected_vol) {
                    if (sum_v < 0.98 * cur.ell.volume) {
                        stack[stack_top++] = {left_idx, left_n, ell_l};
                        stack[stack_top++] = {right_idx, right_n, ell_r};
                        accepted_split = true;
                    }
                }
            }
            if (!accepted_split) {
                glorp_free(left_idx);
                glorp_free(right_idx);
            }
        }

        if (accepted_split) {
            glorp_free(cur.indices);
        } else {
            ellipsoids[num_ellipsoids++] = cur.ell;
            total_volume += cur.ell.volume;
            glorp_free(cur.indices);
        }
    }
}

int MultiEllipsoidPool::count_enclosing(const double* x) const {
    int c = 0;
    for (int i = 0; i < num_ellipsoids; i++) {
        if (ellipsoids[i].contains(x)) c++;
    }
    return c;
}

bool MultiEllipsoidPool::sample_union(Rng& rng, double* out) const {
    if (num_ellipsoids <= 0 || total_volume <= 0.0) return false;
    for (int attempt = 0; attempt < 32; attempt++) {
        double r = rng.uniform01() * total_volume;
        int chosen = num_ellipsoids - 1;
        double acc = 0.0;
        for (int i = 0; i < num_ellipsoids; i++) {
            acc += ellipsoids[i].volume;
            if (r <= acc) {
                chosen = i;
                break;
            }
        }
        ellipsoids[chosen].sample_uniform(rng, out);

        // Reject points outside unit hypercube prior [0, 1]^d
        bool in_prior = true;
        for (int j = 0; j < dim; j++) {
            if (out[j] < 0.0 || out[j] > 1.0) {
                in_prior = false;
                break;
            }
        }
        if (!in_prior) continue;

        // Overlap multiplicity correction so sampling is uniform over union
        if (num_ellipsoids == 1) return true;
        int m = count_enclosing(out);
        if (m <= 1) return true;
        if (rng.uniform01() * static_cast<double>(m) < 1.0) return true;
    }
    return false;
}

} // namespace ns
