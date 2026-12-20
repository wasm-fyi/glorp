#pragma once
#include <stdint.h>

static constexpr int MAX_LINKS = 4;

struct NPendulum {
    int n;
    double mass[MAX_LINKS];
    double length[MAX_LINKS];
    double spring_k[MAX_LINKS];
    double theta_eq[MAX_LINKS];
    double theta[MAX_LINKS];
    double momentum[MAX_LINKS];
    double gravity;

    void init(int links, const double* m, const double* l, const double* k,
              const double* eq, const double* th0, const double* p0, double g);

    double kinetic_energy() const;
    double potential_energy() const;
    double hamiltonian() const;

    // Solves M(theta) * theta_dot = p via Cholesky factorization
    void solve_velocities(const double* th, const double* p, double* theta_dot) const;

    // Computes -dH/dtheta (generalized force on conjugate momentum)
    void compute_dp_dt(const double* th, const double* p, double* dp_dt) const;

    // Symplectic Stormer-Verlet step for non-separable Hamiltonian H(theta, p)
    void step_stormer_verlet(double dt);
};
