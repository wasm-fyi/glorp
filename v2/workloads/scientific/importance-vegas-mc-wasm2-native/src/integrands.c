#include "vegas.h"

/* Abramowitz & Stegun 7.1.26 erf(x) approximation (error < 1.5e-7) */
static double det_erf(double x) {
    int sign = x < 0.0 ? -1 : 1;
    double ax = fabs(x);
    double t = 1.0 / (1.0 + 0.3275911 * ax);
    double y = 1.0 - (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-ax * ax);
    return (double)sign * y;
}

static const double GAUSS_MU1[4] = { 0.31, 0.68, 0.42, 0.77 };
static const double GAUSS_MU2[4] = { 0.73, 0.29, 0.64, 0.22 };
static const double GAUSS_SIG = 0.09;

double integrand_bimodal_gauss_4d(int dim, const double *x, void *ud) {
    (void)dim;
    (void)ud;
    double s2 = 2.0 * GAUSS_SIG * GAUSS_SIG;
    double norm = 1.0 / (sqrt(2.0 * M_PI) * GAUSS_SIG);
    double n4 = norm * norm * norm * norm;

    double d1 = 0.0;
    double d2 = 0.0;
    for (int i = 0; i < 4; i++) {
        double a = x[i] - GAUSS_MU1[i];
        double b = x[i] - GAUSS_MU2[i];
        d1 += a * a;
        d2 += b * b;
    }
    return 0.5 * n4 * (exp(-d1 / s2) + exp(-d2 / s2));
}

double exact_bimodal_gauss_4d(void) {
    double inv_rt2s = 1.0 / (sqrt(2.0) * GAUSS_SIG);
    double p1 = 1.0;
    double p2 = 1.0;
    for (int i = 0; i < 4; i++) {
        double c1 = 0.5 * (det_erf((1.0 - GAUSS_MU1[i]) * inv_rt2s) - det_erf((0.0 - GAUSS_MU1[i]) * inv_rt2s));
        double c2 = 0.5 * (det_erf((1.0 - GAUSS_MU2[i]) * inv_rt2s) - det_erf((0.0 - GAUSS_MU2[i]) * inv_rt2s));
        p1 *= c1;
        p2 *= c2;
    }
    return 0.5 * (p1 + p2);
}

static const double CAUCHY_C[5] = { 0.22, 0.78, 0.37, 0.63, 0.50 };
static const double CAUCHY_G[5] = { 0.06, 0.08, 0.05, 0.09, 0.07 };

double integrand_cauchy_5d(int dim, const double *x, void *ud) {
    (void)dim;
    (void)ud;
    double prod = 1.0;
    for (int i = 0; i < 5; i++) {
        double g = CAUCHY_G[i];
        double c = CAUCHY_C[i];
        double norm = atan((1.0 - c) / g) + atan(c / g);
        double dx = x[i] - c;
        prod *= (g / norm) / (dx * dx + g * g);
    }
    return prod;
}

double integrand_coupled_ridge_6d(int dim, const double *x, void *ud) {
    (void)dim;
    (void)ud;
    double diag = 0.0;
    double osc = 0.0;
    for (int i = 0; i < 6; i++) {
        double d = x[i] - 0.35 - 0.05 * (double)i;
        diag += d * d;
        osc += (double)(i + 1) * x[i];
    }
    return 2.5 * exp(-8.0 * diag) * (1.0 + 0.35 * cos(osc));
}
