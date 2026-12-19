#include "hmc.h"

double rand_uniform01(uint64_t *rng) {
    uint64_t z = glorp_splitmix64(rng) >> 11;
    return (double)z * (1.0 / 9007199254740992.0);
}

double rand_normal(uint64_t *rng) {
    uint64_t u1_i = (glorp_splitmix64(rng) >> 11) + 1ULL;
    uint64_t u2_i = glorp_splitmix64(rng) >> 11;
    double u1 = (double)u1_i * (1.0 / 9007199254740993.0);
    double u2 = (double)u2_i * (1.0 / 9007199254740992.0);
    return sqrt(-2.0 * log(u1)) * cos(2.0 * M_PI * u2);
}

double kinetic_energy(int dim, const double *p, const double *inv_mass) {
    double k = 0.0;
    for (int i = 0; i < dim; i++) {
        k += 0.5 * inv_mass[i] * p[i] * p[i];
    }
    return k;
}

void leapfrog_step(
    const TargetModel *m,
    const double *inv_mass,
    double *q,
    double *p,
    double *grad,
    double *lp,
    double eps
) {
    int dim = m->dim;
    double half_eps = 0.5 * eps;
    for (int i = 0; i < dim; i++) {
        p[i] += half_eps * grad[i];
        q[i] += eps * inv_mass[i] * p[i];
    }
    *lp = m->log_prob_grad(dim, q, grad, m->ctx);
    for (int i = 0; i < dim; i++) {
        p[i] += half_eps * grad[i];
    }
}

bool verify_leapfrog_reversibility(const TargetModel *m, const double *q0, double eps, int n_steps) {
    int dim = m->dim;
    double q[HMC_MAX_DIM], p[HMC_MAX_DIM], p0[HMC_MAX_DIM], grad[HMC_MAX_DIM], inv_mass[HMC_MAX_DIM];
    for (int i = 0; i < dim; i++) {
        q[i] = q0[i];
        p0[i] = 0.35 * cos((double)(i + 1)) - 0.2;
        p[i] = p0[i];
        inv_mass[i] = 1.0;
    }
    double lp = m->log_prob_grad(dim, q, grad, m->ctx);

    for (int s = 0; s < n_steps; s++) {
        leapfrog_step(m, inv_mass, q, p, grad, &lp, eps);
    }
    for (int s = 0; s < n_steps; s++) {
        leapfrog_step(m, inv_mass, q, p, grad, &lp, -eps);
    }

    double err = 0.0;
    for (int i = 0; i < dim; i++) {
        double dq = q[i] - q0[i];
        double dp = p[i] - p0[i];
        err += dq * dq + dp * dp;
    }
    return sqrt(err) < 1e-10;
}
