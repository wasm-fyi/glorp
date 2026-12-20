#include "pendulum.hpp"
#include <math.h>

void NPendulum::init(int links, const double* m, const double* l, const double* k,
                     const double* eq, const double* th0, const double* p0, double g) {
    n = (links > MAX_LINKS) ? MAX_LINKS : links;
    gravity = g;
    for (int i = 0; i < MAX_LINKS; i++) {
        if (i < n) {
            mass[i] = m[i];
            length[i] = l[i];
            spring_k[i] = k[i];
            theta_eq[i] = eq[i];
            theta[i] = th0[i];
            momentum[i] = p0[i];
        } else {
            mass[i] = 0.0;
            length[i] = 1.0;
            spring_k[i] = 0.0;
            theta_eq[i] = 0.0;
            theta[i] = 0.0;
            momentum[i] = 0.0;
        }
    }
}

static void solve_mass_cholesky(int n, const double M[MAX_LINKS][MAX_LINKS],
                                const double* rhs, double* out) {
    double L[MAX_LINKS][MAX_LINKS]{};
    for (int i = 0; i < n; i++) {
        for (int j = 0; j <= i; j++) {
            double sum = M[i][j];
            for (int k = 0; k < j; k++) {
                sum -= L[i][k] * L[j][k];
            }
            if (i == j) {
                L[i][j] = sqrt(sum > 1e-15 ? sum : 1e-15);
            } else {
                L[i][j] = sum / L[j][j];
            }
        }
    }

    double y[MAX_LINKS]{};
    for (int i = 0; i < n; i++) {
        double sum = rhs[i];
        for (int k = 0; k < i; k++) {
            sum -= L[i][k] * y[k];
        }
        y[i] = sum / L[i][i];
    }

    for (int i = n - 1; i >= 0; i--) {
        double sum = y[i];
        for (int k = i + 1; k < n; k++) {
            sum -= L[k][i] * out[k];
        }
        out[i] = sum / L[i][i];
    }
}

static void build_mass_matrix(int n, const double* mass, const double* length,
                              const double* th, double M[MAX_LINKS][MAX_LINKS]) {
    double tail_mass[MAX_LINKS]{};
    double acc = 0.0;
    for (int i = n - 1; i >= 0; i--) {
        acc += mass[i];
        tail_mass[i] = acc;
    }

    for (int i = 0; i < n; i++) {
        M[i][i] = tail_mass[i] * length[i] * length[i];
        for (int j = i + 1; j < n; j++) {
            double val = tail_mass[j] * length[i] * length[j] * cos(th[i] - th[j]);
            M[i][j] = val;
            M[j][i] = val;
        }
    }
}

void NPendulum::solve_velocities(const double* th, const double* p, double* theta_dot) const {
    double M[MAX_LINKS][MAX_LINKS]{};
    build_mass_matrix(n, mass, length, th, M);
    solve_mass_cholesky(n, M, p, theta_dot);
}

double NPendulum::kinetic_energy() const {
    double w[MAX_LINKS]{};
    solve_velocities(theta, momentum, w);
    double t = 0.0;
    for (int i = 0; i < n; i++) {
        t += momentum[i] * w[i];
    }
    return 0.5 * t;
}

double NPendulum::potential_energy() const {
    double tail_mass[MAX_LINKS]{};
    double acc = 0.0;
    for (int i = n - 1; i >= 0; i--) {
        acc += mass[i];
        tail_mass[i] = acc;
    }

    double v = 0.0;
    for (int i = 0; i < n; i++) {
        // Zero potential reference at hanging straight down (theta = 0)
        v += tail_mass[i] * gravity * length[i] * (1.0 - cos(theta[i]));
        double dth = theta[i] - theta_eq[i];
        v += 0.5 * spring_k[i] * dth * dth;
    }
    return v;
}

double NPendulum::hamiltonian() const {
    return kinetic_energy() + potential_energy();
}

void NPendulum::compute_dp_dt(const double* th, const double* p, double* dp_dt) const {
    double w[MAX_LINKS]{};
    solve_velocities(th, p, w);

    double tail_mass[MAX_LINKS]{};
    double acc = 0.0;
    for (int i = n - 1; i >= 0; i--) {
        acc += mass[i];
        tail_mass[i] = acc;
    }

    // -dT/dtheta_i = +0.5 * w^T * (dM/dtheta_i) * w
    // dM_ab / dtheta_i is nonzero only when a=i != b or b=i != a
    for (int i = 0; i < n; i++) {
        double dT_dth = 0.0;
        for (int j = 0; j < n; j++) {
            if (j == i) continue;
            int mx = (i > j) ? i : j;
            double dM_ij = -tail_mass[mx] * length[i] * length[j] * sin(th[i] - th[j]);
            dT_dth += w[i] * dM_ij * w[j];
        }
        double dV_dth = tail_mass[i] * gravity * length[i] * sin(th[i]) +
                        spring_k[i] * (th[i] - theta_eq[i]);
        // dp/dt = -dH/dth = +0.5 * w^T (dM/dth) w - dV/dth
        // Note: w^T (dM/dth_i) w = 2 * sum_{j!=i} w_i * dM_ij * w_j, so 0.5 cancels the 2!
        dp_dt[i] = dT_dth - dV_dth;
    }
}

void NPendulum::step_stormer_verlet(double dt) {
    const double half = 0.5 * dt;
    double p_mid[MAX_LINKS]{};
    double th_next[MAX_LINKS]{};
    double dp[MAX_LINKS]{};
    double w0[MAX_LINKS]{};
    double w1[MAX_LINKS]{};

    for (int i = 0; i < n; i++) p_mid[i] = momentum[i];

    // Stage 1: Implicit half-kick p_{n+1/2} = p_n + (dt/2) * dp_dt(theta_n, p_{n+1/2})
    for (int it = 0; it < 4; it++) {
        compute_dp_dt(theta, p_mid, dp);
        for (int i = 0; i < n; i++) {
            p_mid[i] = momentum[i] + half * dp[i];
        }
    }

    // Stage 2: Implicit trapezoidal drift theta_{n+1} = theta_n + (dt/2)*(M(th_n)^-1 p_mid + M(th_{n+1})^-1 p_mid)
    solve_velocities(theta, p_mid, w0);
    for (int i = 0; i < n; i++) th_next[i] = theta[i] + dt * w0[i];

    for (int it = 0; it < 4; it++) {
        solve_velocities(th_next, p_mid, w1);
        for (int i = 0; i < n; i++) {
            th_next[i] = theta[i] + half * (w0[i] + w1[i]);
        }
    }

    // Stage 3: Explicit half-kick p_{n+1} = p_{n+1/2} + (dt/2) * dp_dt(theta_{n+1}, p_{n+1/2})
    compute_dp_dt(th_next, p_mid, dp);
    for (int i = 0; i < n; i++) {
        theta[i] = th_next[i];
        momentum[i] = p_mid[i] + half * dp[i];
    }
}
