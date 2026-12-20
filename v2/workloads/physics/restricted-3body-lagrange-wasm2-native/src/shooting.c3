module shooting;

import mem;
import cr3bp;

struct PeriodicOrbit {
    bool converged;
    double x0;
    double z0;
    double vy0;
    double half_period;
    double jacobi;
    double max_jacobi_drift;
    double closure_err;
    double stm_trace;
    uint iters;
}

fn PeriodicOrbit solve_lyapunov_orbit(double mu, double x0, double vy0_guess, double dt) {
    PeriodicOrbit out;
    out.converged = false;
    out.x0 = x0;
    out.z0 = 0.0;
    out.vy0 = vy0_guess;

    double vy0 = vy0_guess;
    State42 st;
    JacobiTracker tr;
    double t_half = 0.0;

    for (uint it = 1; it <= 24; it++) {
        cr3bp::state42_init_eye(&st, x0, 0.0, 0.0, 0.0, vy0, 0.0);
        if (!cr3bp::propagate_half_period(mu, &st, dt, 6.5, &t_half, &tr)) {
            return out;
        }
        double vx_half = st.v[3];
        if (mem::m_fabs(vx_half) < 1e-10) {
            out.converged = true;
            out.vy0 = vy0;
            out.half_period = t_half;
            out.jacobi = tr.c0;
            out.max_jacobi_drift = tr.max_drift;
            out.iters = it;
            break;
        }

        double ax = 0.0;
        double ay = 0.0;
        double az = 0.0;
        cr3bp::cr3bp_accel(mu, &st.v[0], &ax, &ay, &az);
        double vy_half = st.v[4];

        double phi14 = st.v[6 + 1 * 6 + 4];
        double phi34 = st.v[6 + 3 * 6 + 4];
        double sens = phi34 - (ax / vy_half) * phi14;
        if (mem::m_fabs(sens) < 1e-12) return out;

        double dvy = -vx_half / sens;
        if (dvy > 0.15) dvy = 0.15;
        if (dvy < -0.15) dvy = -0.15;
        vy0 += dvy;
    }

    if (!out.converged) return out;

    // Propagate full period (2 * t_half) and check closure + monodromy STM trace
    cr3bp::state42_init_eye(&st, out.x0, 0.0, 0.0, 0.0, out.vy0, 0.0);
    double full_t = 2.0 * out.half_period;
    int n_steps = (int)(full_t / dt);
    double dt_exact = full_t / (double)n_steps;
    JacobiTracker full_tr;
    cr3bp::tracker_init(&full_tr, cr3bp::jacobi_constant(mu, &st.v[0]));
    for (int s = 0; s < n_steps; s++) {
        cr3bp::rk4_step_42(mu, &st, dt_exact);
        cr3bp::tracker_record(&full_tr, cr3bp::jacobi_constant(mu, &st.v[0]));
    }
    double dx = st.v[0] - out.x0;
    double dy = st.v[1];
    double dvx = st.v[3];
    double dvy = st.v[4] - out.vy0;
    out.closure_err = mem::m_sqrt(dx * dx + dy * dy + dvx * dvx + dvy * dvy);
    out.max_jacobi_drift = full_tr.max_drift;
    out.stm_trace = st.v[6 + 0 * 6 + 0] + st.v[6 + 1 * 6 + 1] + st.v[6 + 2 * 6 + 2]
                  + st.v[6 + 3 * 6 + 3] + st.v[6 + 4 * 6 + 4] + st.v[6 + 5 * 6 + 5];
    return out;
}

fn PeriodicOrbit solve_halo_orbit(double mu, double x0_guess, double z0, double vy0_guess, double dt) {
    PeriodicOrbit out;
    out.converged = false;
    out.z0 = z0;

    double x0 = x0_guess;
    double vy0 = vy0_guess;
    State42 st;
    JacobiTracker tr;
    double t_half = 0.0;

    for (uint it = 1; it <= 30; it++) {
        cr3bp::state42_init_eye(&st, x0, 0.0, z0, 0.0, vy0, 0.0);
        if (!cr3bp::propagate_half_period(mu, &st, dt, 6.5, &t_half, &tr)) {
            return out;
        }
        double vx_h = st.v[3];
        double vz_h = st.v[5];
        if (mem::m_fabs(vx_h) < 1e-10 && mem::m_fabs(vz_h) < 1e-10) {
            out.converged = true;
            out.x0 = x0;
            out.vy0 = vy0;
            out.half_period = t_half;
            out.jacobi = tr.c0;
            out.max_jacobi_drift = tr.max_drift;
            out.iters = it;
            break;
        }

        double ax = 0.0;
        double ay = 0.0;
        double az = 0.0;
        cr3bp::cr3bp_accel(mu, &st.v[0], &ax, &ay, &az);
        double vy_h = st.v[4];

        // 2x2 STM differential corrector fixing z0, updating (x0, vy0)
        double p10 = st.v[6 + 1 * 6 + 0];
        double p14 = st.v[6 + 1 * 6 + 4];
        double p30 = st.v[6 + 3 * 6 + 0];
        double p34 = st.v[6 + 3 * 6 + 4];
        double p50 = st.v[6 + 5 * 6 + 0];
        double p54 = st.v[6 + 5 * 6 + 4];

        double m00 = p30 - (ax / vy_h) * p10;
        double m01 = p34 - (ax / vy_h) * p14;
        double m10 = p50 - (az / vy_h) * p10;
        double m11 = p54 - (az / vy_h) * p14;

        double det = m00 * m11 - m01 * m10;
        if (mem::m_fabs(det) < 1e-14) return out;

        double dx0 = (-m11 * vx_h + m01 * vz_h) / det;
        double dvy0 = (m10 * vx_h - m00 * vz_h) / det;

        // Damped Newton step for global stability
        double step_norm = mem::m_sqrt(dx0 * dx0 + dvy0 * dvy0);
        if (step_norm > 0.04) {
            double sc = 0.04 / step_norm;
            dx0 *= sc;
            dvy0 *= sc;
        }
        x0 += dx0;
        vy0 += dvy0;
    }

    if (!out.converged) return out;

    // Verify full-period closure & Jacobi constant conservation
    cr3bp::state42_init_eye(&st, out.x0, 0.0, out.z0, 0.0, out.vy0, 0.0);
    double full_t = 2.0 * out.half_period;
    int n_steps = (int)(full_t / dt);
    double dt_exact = full_t / (double)n_steps;
    JacobiTracker full_tr;
    cr3bp::tracker_init(&full_tr, cr3bp::jacobi_constant(mu, &st.v[0]));
    for (int s = 0; s < n_steps; s++) {
        cr3bp::rk4_step_42(mu, &st, dt_exact);
        cr3bp::tracker_record(&full_tr, cr3bp::jacobi_constant(mu, &st.v[0]));
    }
    double dx = st.v[0] - out.x0;
    double dy = st.v[1];
    double dz = st.v[2] - out.z0;
    double dvx = st.v[3];
    double dvy = st.v[4] - out.vy0;
    double dvz = st.v[5];
    out.closure_err = mem::m_sqrt(dx * dx + dy * dy + dz * dz + dvx * dvx + dvy * dvy + dvz * dvz);
    out.max_jacobi_drift = full_tr.max_drift;
    out.stm_trace = st.v[6 + 0 * 6 + 0] + st.v[6 + 1 * 6 + 1] + st.v[6 + 2 * 6 + 2]
                  + st.v[6 + 3 * 6 + 3] + st.v[6 + 4 * 6 + 4] + st.v[6 + 5 * 6 + 5];
    return out;
}
