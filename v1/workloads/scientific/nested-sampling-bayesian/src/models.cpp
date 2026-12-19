#include "models.hpp"
#include "linalg.hpp"
#include "prng.hpp"
#include <math.h>

namespace ns {

static constexpr int RV_OBS = 36;
static double g_rv_t[RV_OBS];
static double g_rv_v[RV_OBS];
static double g_rv_err[RV_OBS];
static bool g_rv_initialized = false;

void init_problem_data() {
    if (g_rv_initialized) return;
    Rng rng;
    rng.seed(0x52564D4F44454C31ULL);

    // True parameters: v0 = 1.8 m/s, K1 = 6.5, w1 = 0.62, phi1 = 1.1,
    //                  K2 = 3.2, w2 = 1.45, sigma_jit = 0.45
    const double v0 = 1.8;
    const double K1 = 6.5, w1 = 0.62, phi1 = 1.1;
    const double K2 = 3.2, w2 = 1.45, phi2 = 2.4;
    const double sigma_jit = 0.45;

    for (int i = 0; i < RV_OBS; i++) {
        double t = 0.45 * static_cast<double>(i) + 0.12 * rng.uniform01();
        double sig_inst = 0.35 + 0.15 * rng.uniform01();
        double tot_sig = sqrt(sig_inst * sig_inst + sigma_jit * sigma_jit);
        double mu = v0 + K1 * sin(w1 * t + phi1) + K2 * sin(w2 * t + phi2);
        g_rv_t[i] = t;
        g_rv_err[i] = sig_inst;
        g_rv_v[i] = mu + tot_sig * rng.normal01();
    }
    g_rv_initialized = true;
}

void map_prior(const BayesianProblem& prob, const double* u, double* theta) {
    switch (prob.kind) {
    case ModelKind::GaussianShells6D:
        // [-6, 6]^6
        for (int i = 0; i < prob.dim; i++) {
            theta[i] = -6.0 + 12.0 * u[i];
        }
        break;
    case ModelKind::RosenbrockBanana5D:
        // [-3, 3]^5
        for (int i = 0; i < prob.dim; i++) {
            theta[i] = -3.0 + 6.0 * u[i];
        }
        break;
    case ModelKind::ExoplanetRV7D:
        // v0 in [-5, 5], K1 in [0, 12], w1 in [0.2, 1.2], phi1 in [0, 2pi],
        // K2 in [0, 8], w2 in [1.0, 2.2], phi2 in [0, 2pi], sigma_jit in [0.05, 2.0]
        theta[0] = -5.0 + 10.0 * u[0];
        theta[1] = 12.0 * u[1];
        theta[2] = 0.2 + 1.0 * u[2];
        theta[3] = 2.0 * M_PI * u[3];
        theta[4] = 8.0 * u[4];
        theta[5] = 1.0 + 1.2 * u[5];
        theta[6] = 2.0 * M_PI * u[6];
        theta[7] = 0.05 + 1.95 * u[7];
        break;
    }
}

static double log_shell(int d, const double* theta, double c0, double r0, double w) {
    double dist2 = (theta[0] - c0) * (theta[0] - c0);
    for (int i = 1; i < d; i++) dist2 += theta[i] * theta[i];
    double r = sqrt(dist2);
    double dr = (r - r0) / w;
    return -0.5 * dr * dr - 0.5 * log(2.0 * M_PI * w * w);
}

double eval_log_likelihood(const BayesianProblem& prob, const double* u) {
    double theta[MAX_DIM];
    map_prior(prob, u, theta);

    switch (prob.kind) {
    case ModelKind::GaussianShells6D: {
        double l1 = log_shell(prob.dim, theta, -3.5, 2.0, 0.12);
        double l2 = log_shell(prob.dim, theta,  3.5, 2.0, 0.12);
        return logsumexp2(l1, l2);
    }
    case ModelKind::RosenbrockBanana5D: {
        // Tempered multi-dimensional Rosenbrock log-likelihood
        double sum = 0.0;
        for (int i = 0; i < prob.dim - 1; i++) {
            double t1 = theta[i + 1] - theta[i] * theta[i];
            double t2 = 1.0 - theta[i];
            sum += 20.0 * t1 * t1 + t2 * t2;
        }
        return -0.5 * sum;
    }
    case ModelKind::ExoplanetRV7D: {
        double v0 = theta[0];
        double K1 = theta[1], w1 = theta[2], phi1 = theta[3];
        double K2 = theta[4], w2 = theta[5], phi2 = theta[6];
        double sj = theta[7];
        double sj2 = sj * sj;
        double ll = 0.0;
        for (int i = 0; i < RV_OBS; i++) {
            double t = g_rv_t[i];
            double pred = v0 + K1 * sin(w1 * t + phi1) + K2 * sin(w2 * t + phi2);
            double res = g_rv_v[i] - pred;
            double var = g_rv_err[i] * g_rv_err[i] + sj2;
            ll += -0.5 * (log(2.0 * M_PI * var) + (res * res) / var);
        }
        return ll;
    }
    }
    return -1e30;
}

} // namespace ns
