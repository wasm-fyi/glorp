#include "teaser.hpp"
#include "glorp_shim.h"

namespace teaser {

double adaptive_voting_1d(const double *centers, const double *radii, int32_t m);

static double pseudo_normal(uint64_t *rng) {
    double acc = 0.0;
    for (int k = 0; k < 12; k++) {
        acc += (double)(glorp_splitmix64(rng) >> 11) * (1.0 / 9007199254740992.0);
    }
    return acc - 6.0;
}

void generate_pcr_problem(PcrProblem &prob, double scale, Vec3 axis, double angle, Vec3 trans,
                          int32_t n_total, int32_t n_inliers, uint64_t seed)
{
    prob.n = n_total;
    prob.n_true_inliers = n_inliers;
    prob.noise_bound = 0.04;
    prob.true_scale = scale;
    prob.true_rot = rotation_from_axis_angle(axis, angle);
    prob.true_trans = trans;

    uint64_t rng = seed;
    for (int32_t i = 0; i < n_total; i++) {
        double ax = ((double)(glorp_splitmix64(&rng) >> 11) / 9007199254740992.0 - 0.5) * 8.0;
        double ay = ((double)(glorp_splitmix64(&rng) >> 11) / 9007199254740992.0 - 0.5) * 8.0;
        double az = ((double)(glorp_splitmix64(&rng) >> 11) / 9007199254740992.0 - 0.5) * 8.0;
        prob.src[i] = {ax, ay, az};

        if (i < n_inliers) {
            Vec3 tb = v_add(v_scale(mat3_mul_vec(prob.true_rot, prob.src[i]), scale), trans);
            prob.dst[i] = {
                tb.x + 0.008 * pseudo_normal(&rng),
                tb.y + 0.008 * pseudo_normal(&rng),
                tb.z + 0.008 * pseudo_normal(&rng)
            };
        } else {
            /* Gross random outlier correspondence (~90% outlier regime) */
            double bx = ((double)(glorp_splitmix64(&rng) >> 11) / 9007199254740992.0 - 0.5) * 24.0;
            double by = ((double)(glorp_splitmix64(&rng) >> 11) / 9007199254740992.0 - 0.5) * 24.0;
            double bz = ((double)(glorp_splitmix64(&rng) >> 11) / 9007199254740992.0 - 0.5) * 24.0;
            prob.dst[i] = {bx, by, bz};
        }
    }
}

/* Stage 3: GNC-TLS Rotation Estimation */
void estimate_rotation_gnc_tls(const Vec3 *src, const Vec3 *dst, int32_t n, double scale_est,
                             double noise_bound, Mat3 &R_out, int32_t &iters_out)
{
    if (n <= 0) {
        R_out = {{1,0,0, 0,1,0, 0,0,1}};
        iters_out = 0;
        return;
    }

    /* Form pairwise difference vectors relative to weighted centroid / pairwise TRIMs */
    Vec3 *scaled_src = (Vec3 *)glorp_malloc((size_t)n * sizeof(Vec3));
    double *weights = (double *)glorp_malloc((size_t)n * sizeof(double));
    for (int32_t i = 0; i < n; i++) {
        scaled_src[i] = v_scale(src[i], scale_est);
        weights[i] = 1.0;
    }

    const double c_bar2 = (2.5 * noise_bound) * (2.5 * noise_bound);
    Mat3 R = solve_weighted_rotation(scaled_src, dst, weights, n);

    /* Compute initial max residual to initialize GNC surrogate parameter mu */
    Vec3 t0{0, 0, 0};
    double wsum = 0.0;
    for (int32_t i = 0; i < n; i++) {
        t0 = v_add(t0, v_sub(dst[i], mat3_mul_vec(R, scaled_src[i])));
        wsum += 1.0;
    }
    t0 = v_scale(t0, 1.0 / wsum);

    double max_r2 = c_bar2;
    for (int32_t i = 0; i < n; i++) {
        Vec3 e = v_sub(dst[i], v_add(mat3_mul_vec(R, scaled_src[i]), t0));
        double r2 = v_dot(e, e);
        if (r2 > max_r2) max_r2 = r2;
    }

    double mu = c_bar2 / (2.0 * max_r2 - c_bar2);
    if (mu < 1e-4) mu = 1e-4;
    double prev_obj = 1e30;
    int32_t iters = 0;

    for (int32_t iter = 0; iter < 40; iter++) {
        iters = iter + 1;
        /* Update translation estimate given current weights & rotation */
        Vec3 tw{0, 0, 0};
        double ws = 0.0;
        for (int32_t i = 0; i < n; i++) {
            tw = v_add(tw, v_scale(v_sub(dst[i], mat3_mul_vec(R, scaled_src[i])), weights[i]));
            ws += weights[i];
        }
        if (ws > 1e-12) tw = v_scale(tw, 1.0 / ws);

        /* Black-Rangarajan GNC-TLS closed-form weight update */
        double obj = 0.0;
        double th1 = (mu + 1.0) / mu * c_bar2;
        double th2 = mu / (mu + 1.0) * c_bar2;
        for (int32_t i = 0; i < n; i++) {
            Vec3 e = v_sub(dst[i], v_add(mat3_mul_vec(R, scaled_src[i]), tw));
            double r2 = v_dot(e, e);
            if (r2 >= th1) {
                weights[i] = 0.0;
                obj += c_bar2;
            } else if (r2 <= th2) {
                weights[i] = 1.0;
                obj += r2;
            } else {
                double sq = sqrt(c_bar2 * mu * (mu + 1.0) / r2) - mu;
                weights[i] = (sq > 0.0) ? sq : 0.0;
                obj += weights[i] * r2;
            }
        }

        R = solve_weighted_rotation(scaled_src, dst, weights, n);
        if (iter > 4 && fabs(obj - prev_obj) < 1e-8) break;
        prev_obj = obj;
        mu *= 1.45;
        if (mu > 1e5) break;
    }

    R_out = R;
    iters_out = iters;
    glorp_free(scaled_src);
    glorp_free(weights);
}

/* Stage 4: Component-wise 1D Adaptive Voting Translation Estimation */
Vec3 estimate_translation_voting(const Vec3 *src, const Vec3 *dst, int32_t n,
                                 double scale_est, const Mat3 &R, double noise_bound)
{
    double *cx = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *cy = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *cz = (double *)glorp_malloc((size_t)n * sizeof(double));
    double *rad = (double *)glorp_malloc((size_t)n * sizeof(double));

    for (int32_t i = 0; i < n; i++) {
        Vec3 diff = v_sub(dst[i], v_scale(mat3_mul_vec(R, src[i]), scale_est));
        cx[i] = diff.x;
        cy[i] = diff.y;
        cz[i] = diff.z;
        rad[i] = 2.5 * noise_bound;
    }

    Vec3 t{
        adaptive_voting_1d(cx, rad, n),
        adaptive_voting_1d(cy, rad, n),
        adaptive_voting_1d(cz, rad, n)
    };

    glorp_free(cx);
    glorp_free(cy);
    glorp_free(cz);
    glorp_free(rad);
    return t;
}

} // namespace teaser
