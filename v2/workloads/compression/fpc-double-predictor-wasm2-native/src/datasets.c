#include "datasets.h"
#include <math.h>
#include <stdint.h>
#include <string.h>

static void lorenz_rhs(double x, double y, double z, double *dx, double *dy, double *dz) {
    const double sigma = 10.0;
    const double rho = 28.0;
    const double beta = 8.0 / 3.0;
    *dx = sigma * (y - x);
    *dy = x * (rho - z) - y;
    *dz = x * y - beta * z;
}

void gen_lorenz_rk4(double *out, size_t n_doubles) {
    double x = 1.0, y = 1.0, z = 1.0;
    const double dt = 0.005;
    size_t steps = n_doubles / 3;
    for (size_t i = 0; i < steps; i++) {
        out[i * 3 + 0] = x;
        out[i * 3 + 1] = y;
        out[i * 3 + 2] = z;

        double k1x, k1y, k1z;
        double k2x, k2y, k2z;
        double k3x, k3y, k3z;
        double k4x, k4y, k4z;

        lorenz_rhs(x, y, z, &k1x, &k1y, &k1z);
        lorenz_rhs(x + 0.5 * dt * k1x, y + 0.5 * dt * k1y, z + 0.5 * dt * k1z, &k2x, &k2y, &k2z);
        lorenz_rhs(x + 0.5 * dt * k2x, y + 0.5 * dt * k2y, z + 0.5 * dt * k2z, &k3x, &k3y, &k3z);
        lorenz_rhs(x + dt * k3x, y + dt * k3y, z + dt * k3z, &k4x, &k4y, &k4z);

        x += (dt / 6.0) * (k1x + 2.0 * k2x + 2.0 * k3x + k4x);
        y += (dt / 6.0) * (k1y + 2.0 * k2y + 2.0 * k3y + k4y);
        z += (dt / 6.0) * (k1z + 2.0 * k2z + 2.0 * k3z + k4z);
    }
}

void gen_heat_diffusion(double *out, size_t n_doubles) {
    const size_t nx = 32;
    size_t steps = n_doubles / nx;
    double u[32];
    double next[32];
    for (size_t i = 0; i < nx; i++) {
        double xi = (double)i / (double)(nx - 1);
        u[i] = 300.0 + 80.0 * sin(M_PI * xi) + 15.0 * cos(3.0 * M_PI * xi);
    }
    const double alpha = 0.22;
    for (size_t t = 0; t < steps; t++) {
        for (size_t i = 0; i < nx; i++) {
            out[t * nx + i] = u[i];
        }
        next[0] = 300.0;
        next[nx - 1] = 300.0;
        for (size_t i = 1; i + 1 < nx; i++) {
            double lap = u[i - 1] - 2.0 * u[i] + u[i + 1];
            double pulse = (t == 12 && i >= 14 && i <= 17) ? 12.5 : 0.0;
            next[i] = u[i] + alpha * lap + pulse;
        }
        for (size_t i = 0; i < nx; i++) {
            u[i] = next[i];
        }
    }
}

void gen_kepler_orbit(double *out, size_t n_doubles) {
    const double a = 1.496e11;
    const double e = 0.2056;
    const double mu = 1.3271244e20;
    const double n_mean = sqrt(mu / (a * a * a));
    size_t steps = n_doubles / 4;

    for (size_t i = 0; i < steps; i++) {
        double M = fmod((double)i * 0.025, 2.0 * M_PI);
        double E = M;
        for (int it = 0; it < 6; it++) {
            double f = E - e * sin(E) - M;
            double fp = 1.0 - e * cos(E);
            E -= f / fp;
        }
        double r = a * (1.0 - e * cos(E));
        double cos_nu = (cos(E) - e) / (1.0 - e * cos(E));
        double sin_nu = (sqrt(1.0 - e * e) * sin(E)) / (1.0 - e * cos(E));
        double theta = atan2(sin_nu, cos_nu);
        double fac = (n_mean * a) / (1.0 - e * cos(E));
        double vx = -fac * sin(E);
        double vy = fac * sqrt(1.0 - e * e) * cos(E);

        out[i * 4 + 0] = r;
        out[i * 4 + 1] = theta;
        out[i * 4 + 2] = vx;
        out[i * 4 + 3] = vy;
    }
}

static double norm_cdf(double x) {
    /* Abramowitz & Stegun 7.1.26 approximation */
    double sign = (x < 0.0) ? -1.0 : 1.0;
    double ax = fabs(x) / sqrt(2.0);
    double t = 1.0 / (1.0 + 0.3275911 * ax);
    double poly = (((((1.061405429 * t - 1.453152027) * t) + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t;
    double erf_ax = 1.0 - poly * exp(-ax * ax);
    return 0.5 * (1.0 + sign * erf_ax);
}

void gen_blackscholes_and_edges(double *out, size_t n_doubles) {
    const double r = 0.045;
    const double vol = 0.22;
    size_t idx = 0;

    /* 960 option grid evaluations (30 spots x 16 strikes x 2 call/put) */
    for (int s_i = 0; s_i < 30 && idx + 1 < n_doubles; s_i++) {
        double S = 85.0 + 1.5 * (double)s_i;
        for (int k_i = 0; k_i < 16 && idx + 1 < n_doubles; k_i++) {
            double K = 90.0 + 2.0 * (double)k_i;
            double T = 0.25 + 0.05 * (double)(k_i & 3);
            double sqrtT = sqrt(T);
            double d1 = (log(S / K) + (r + 0.5 * vol * vol) * T) / (vol * sqrtT);
            double d2 = d1 - vol * sqrtT;
            double discK = K * exp(-r * T);
            double call = S * norm_cdf(d1) - discK * norm_cdf(d2);
            double put = discK * norm_cdf(-d2) - S * norm_cdf(-d1);
            out[idx++] = call;
            out[idx++] = put;
        }
    }

    /* Remaining 64 slots: repeated plateaus + IEEE-754 edge bit patterns (-0.0, Inf, NaN, subnormals) */
    const uint64_t specials[8] = {
        0x0000000000000000ULL, /* +0.0 */
        0x8000000000000000ULL, /* -0.0 */
        0x7ff0000000000000ULL, /* +Inf */
        0xfff0000000000000ULL, /* -Inf */
        0x7ff8000000001234ULL, /* qNaN payload 1 */
        0xfff80000deadbeefULL, /* qNaN payload 2 */
        0x0000000000000001ULL, /* min subnormal */
        0x3ff0000000000000ULL  /* 1.0 */
    };
    size_t j = 0;
    while (idx < n_doubles) {
        uint64_t bits = (j < 24) ? specials[j & 7] : specials[7];
        memcpy(&out[idx++], &bits, sizeof(double));
        j++;
    }
}
