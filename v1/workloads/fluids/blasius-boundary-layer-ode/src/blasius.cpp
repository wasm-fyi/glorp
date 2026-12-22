#include "blasius.hpp"
#include <math.h>

namespace {

static inline SimilarityState rhs_blasius(const SimilarityState &s) {
    return SimilarityState{s.fp, s.fpp, -0.5 * s.f * s.fpp};
}

static inline SimilarityState rhs_falkner_skan(const SimilarityState &s, double beta) {
    return SimilarityState{s.fp, s.fpp, -s.f * s.fpp - beta * (1.0 - s.fp * s.fp)};
}

template <typename RhsFn>
static SimilarityState integrate_rk4(
    double fpp0,
    double eta_max,
    uint32_t steps,
    RhsFn rhs,
    double *profile_f,
    double *profile_fp,
    double *profile_fpp
) {
    const double h = eta_max / (double)steps;
    const double h2 = 0.5 * h;
    const double h6 = h / 6.0;
    SimilarityState s{0.0, 0.0, fpp0};

    if (profile_f) {
        profile_f[0] = s.f;
        profile_fp[0] = s.fp;
        profile_fpp[0] = s.fpp;
    }

    for (uint32_t i = 0; i < steps; i++) {
        SimilarityState k1 = rhs(s);
        SimilarityState s2{s.f + h2 * k1.f, s.fp + h2 * k1.fp, s.fpp + h2 * k1.fpp};
        SimilarityState k2 = rhs(s2);
        SimilarityState s3{s.f + h2 * k2.f, s.fp + h2 * k2.fp, s.fpp + h2 * k2.fpp};
        SimilarityState k3 = rhs(s3);
        SimilarityState s4{s.f + h * k3.f, s.fp + h * k3.fp, s.fpp + h * k3.fpp};
        SimilarityState k4 = rhs(s4);

        s.f   += h6 * (k1.f   + 2.0 * (k2.f   + k3.f)   + k4.f);
        s.fp  += h6 * (k1.fp  + 2.0 * (k2.fp  + k3.fp)  + k4.fp);
        s.fpp += h6 * (k1.fpp + 2.0 * (k2.fpp + k3.fpp) + k4.fpp);

        if (profile_f) {
            profile_f[i + 1] = s.f;
            profile_fp[i + 1] = s.fp;
            profile_fpp[i + 1] = s.fpp;
        }
    }
    return s;
}

} // namespace

BoundaryLayerResult solve_blasius_rk4(
    double eta_max,
    uint32_t steps,
    double *profile_f,
    double *profile_fp,
    double *profile_fpp
) {
    auto rhs = [](const SimilarityState &s) { return rhs_blasius(s); };

    double s0 = 0.25;
    double s1 = 0.45;
    double r0 = integrate_rk4(s0, eta_max, steps, rhs, nullptr, nullptr, nullptr).fp - 1.0;
    double r1 = integrate_rk4(s1, eta_max, steps, rhs, nullptr, nullptr, nullptr).fp - 1.0;

    uint32_t iter = 0;
    for (; iter < 40; iter++) {
        if (fabs(r1) < 1e-12 || fabs(r1 - r0) < 1e-15) break;
        double s2 = s1 - r1 * (s1 - s0) / (r1 - r0);
        s0 = s1;
        r0 = r1;
        s1 = s2;
        r1 = integrate_rk4(s1, eta_max, steps, rhs, nullptr, nullptr, nullptr).fp - 1.0;
    }

    integrate_rk4(s1, eta_max, steps, rhs, profile_f, profile_fp, profile_fpp);

    // Trapezoidal quadrature for displacement & momentum thickness
    const double h = eta_max / (double)steps;
    double delta_star = 0.0;
    double theta = 0.0;
    for (uint32_t i = 0; i <= steps; i++) {
        double w = (i == 0 || i == steps) ? 0.5 : 1.0;
        double u = profile_fp[i];
        delta_star += w * (1.0 - u) * h;
        theta += w * u * (1.0 - u) * h;
    }

    return BoundaryLayerResult{
        s1,
        delta_star,
        theta,
        delta_star / theta,
        r1,
        iter
    };
}

bool solve_falkner_skan_rk4(
    double beta,
    double eta_max,
    uint32_t steps,
    double lower_shear,
    double upper_shear,
    double &wall_shear
) {
    auto rhs = [beta](const SimilarityState &s) { return rhs_falkner_skan(s, beta); };

    auto residual = [&](double shear) {
        return integrate_rk4(shear, eta_max, steps, rhs, nullptr, nullptr, nullptr).fp - 1.0;
    };
    const double lower_residual = residual(lower_shear);
    const double upper_residual = residual(upper_shear);
    if (!isfinite(lower_residual) || !isfinite(upper_residual) ||
        lower_residual >= 0.0 || upper_residual <= 0.0) return false;

    for (uint32_t iter = 0; iter < 48; iter++) {
        const double midpoint = lower_shear + 0.5 * (upper_shear - lower_shear);
        const double error = residual(midpoint);
        if (!isfinite(error)) return false;
        if (fabs(error) <= 1e-11) {
            wall_shear = midpoint;
            return true;
        }
        if (error < 0.0) lower_shear = midpoint;
        else upper_shear = midpoint;
    }
    return false;
}
