module cr3bp;

import mem;

struct State42 {
    double[42] v; // [0..5] = (x, y, z, vx, vy, vz), [6..41] = 6x6 STM row-major
}

struct JacobiTracker {
    double c0;
    double c_min;
    double c_max;
    double max_drift;
    uint samples;
}

fn void tracker_init(JacobiTracker* tr, double c0) {
    tr.c0 = c0;
    tr.c_min = c0;
    tr.c_max = c0;
    tr.max_drift = 0.0;
    tr.samples = 1;
}

fn void tracker_record(JacobiTracker* tr, double c) {
    if (c < tr.c_min) tr.c_min = c;
    if (c > tr.c_max) tr.c_max = c;
    double d = mem::m_fabs(c - tr.c0);
    if (d > tr.max_drift) tr.max_drift = d;
    tr.samples++;
}

fn double jacobi_constant(double mu, double* s) {
    double x = s[0];
    double y = s[1];
    double z = s[2];
    double vx = s[3];
    double vy = s[4];
    double vz = s[5];
    double x1 = x + mu;
    double x2 = x - 1.0 + mu;
    double r1 = mem::m_sqrt(x1 * x1 + y * y + z * z);
    double r2 = mem::m_sqrt(x2 * x2 + y * y + z * z);
    double omega = 0.5 * (x * x + y * y) + (1.0 - mu) / r1 + mu / r2;
    return 2.0 * omega - (vx * vx + vy * vy + vz * vz);
}

fn double find_collinear_lagrange(double mu, int point_id) {
    // point_id: 1 = L1, 2 = L2, 3 = L3
    double gamma = mem::m_cbrt(mu / 3.0);
    double x;
    if (point_id == 1) {
        x = (1.0 - mu) - gamma;
    } else if (point_id == 2) {
        x = (1.0 - mu) + gamma;
    } else {
        x = -1.0 - (5.0 / 12.0) * mu;
    }

    for (int it = 0; it < 32; it++) {
        double d1 = x + mu;
        double d2 = x - (1.0 - mu);
        double ad1 = mem::m_fabs(d1);
        double ad2 = mem::m_fabs(d2);
        double sgn1 = d1 >= 0.0 ? 1.0 : -1.0;
        double sgn2 = d2 >= 0.0 ? 1.0 : -1.0;

        double f = x - (1.0 - mu) * sgn1 / (ad1 * ad1) - mu * sgn2 / (ad2 * ad2);
        double df = 1.0 + 2.0 * (1.0 - mu) / (ad1 * ad1 * ad1) + 2.0 * mu / (ad2 * ad2 * ad2);
        double step = f / df;
        x -= step;
        if (mem::m_fabs(step) < 1e-14) break;
    }
    return x;
}

fn void state42_init_eye(State42* st, double x, double y, double z, double vx, double vy, double vz) {
    for (int i = 0; i < 42; i++) st.v[i] = 0.0;
    st.v[0] = x; st.v[1] = y; st.v[2] = z;
    st.v[3] = vx; st.v[4] = vy; st.v[5] = vz;
    for (int i = 0; i < 6; i++) {
        st.v[6 + i * 6 + i] = 1.0;
    }
}

fn void cr3bp_accel(double mu, double* s, double* ax_out, double* ay_out, double* az_out) {
    double x = s[0];
    double y = s[1];
    double z = s[2];
    double vx = s[3];
    double vy = s[4];
    double x1 = x + mu;
    double x2 = x - 1.0 + mu;
    double y2z2 = y * y + z * z;
    double r1_2 = x1 * x1 + y2z2;
    double r2_2 = x2 * x2 + y2z2;
    double r1_3 = r1_2 * mem::m_sqrt(r1_2);
    double r2_3 = r2_2 * mem::m_sqrt(r2_2);
    double k1 = (1.0 - mu) / r1_3;
    double k2 = mu / r2_3;

    *ax_out = 2.0 * vy + x - k1 * x1 - k2 * x2;
    *ay_out = -2.0 * vx + y - (k1 + k2) * y;
    *az_out = -(k1 + k2) * z;
}

fn void cr3bp_rhs_42(double mu, State42* st, State42* d) {
    double x = st.v[0];
    double y = st.v[1];
    double z = st.v[2];
    double vx = st.v[3];
    double vy = st.v[4];
    double vz = st.v[5];

    double x1 = x + mu;
    double x2 = x - 1.0 + mu;
    double y2z2 = y * y + z * z;
    double r1_2 = x1 * x1 + y2z2;
    double r2_2 = x2 * x2 + y2z2;
    double r1 = mem::m_sqrt(r1_2);
    double r2 = mem::m_sqrt(r2_2);
    double r1_3 = r1_2 * r1;
    double r2_3 = r2_2 * r2;
    double r1_5 = r1_3 * r1_2;
    double r2_5 = r2_3 * r2_2;

    double k1 = (1.0 - mu) / r1_3;
    double k2 = mu / r2_3;
    double m1_5 = 3.0 * (1.0 - mu) / r1_5;
    double m2_5 = 3.0 * mu / r2_5;

    d.v[0] = vx;
    d.v[1] = vy;
    d.v[2] = vz;
    d.v[3] = 2.0 * vy + x - k1 * x1 - k2 * x2;
    d.v[4] = -2.0 * vx + y - (k1 + k2) * y;
    d.v[5] = -(k1 + k2) * z;

    // Pseudo-potential Hessian U''
    double ksum = k1 + k2;
    double uxx = 1.0 - ksum + m1_5 * x1 * x1 + m2_5 * x2 * x2;
    double uyy = 1.0 - ksum + (m1_5 + m2_5) * y * y;
    double uzz = -ksum + (m1_5 + m2_5) * z * z;
    double uxy = (m1_5 * x1 + m2_5 * x2) * y;
    double uxz = (m1_5 * x1 + m2_5 * x2) * z;
    double uyz = (m1_5 + m2_5) * y * z;

    // dPhi/dt = A * Phi
    // Row 0..2: Phi[3..5][col]
    // Row 3: uxx*Phi[0] + uxy*Phi[1] + uxz*Phi[2] + 2*Phi[4]
    // Row 4: uxy*Phi[0] + uyy*Phi[1] + uyz*Phi[2] - 2*Phi[3]
    // Row 5: uxz*Phi[0] + uyz*Phi[1] + uzz*Phi[2]
    for (int col = 0; col < 6; col++) {
        double p0 = st.v[6 + 0 * 6 + col];
        double p1 = st.v[6 + 1 * 6 + col];
        double p2 = st.v[6 + 2 * 6 + col];
        double p3 = st.v[6 + 3 * 6 + col];
        double p4 = st.v[6 + 4 * 6 + col];
        double p5 = st.v[6 + 5 * 6 + col];

        d.v[6 + 0 * 6 + col] = p3;
        d.v[6 + 1 * 6 + col] = p4;
        d.v[6 + 2 * 6 + col] = p5;
        d.v[6 + 3 * 6 + col] = uxx * p0 + uxy * p1 + uxz * p2 + 2.0 * p4;
        d.v[6 + 4 * 6 + col] = uxy * p0 + uyy * p1 + uyz * p2 - 2.0 * p3;
        d.v[6 + 5 * 6 + col] = uxz * p0 + uyz * p1 + uzz * p2;
    }
}

fn void rk4_step_42(double mu, State42* st, double dt) {
    State42 k1, k2, k3, k4, tmp;
    cr3bp_rhs_42(mu, st, &k1);

    double h2 = 0.5 * dt;
    for (int i = 0; i < 42; i++) tmp.v[i] = st.v[i] + h2 * k1.v[i];
    cr3bp_rhs_42(mu, &tmp, &k2);

    for (int i = 0; i < 42; i++) tmp.v[i] = st.v[i] + h2 * k2.v[i];
    cr3bp_rhs_42(mu, &tmp, &k3);

    for (int i = 0; i < 42; i++) tmp.v[i] = st.v[i] + dt * k3.v[i];
    cr3bp_rhs_42(mu, &tmp, &k4);

    double h6 = dt / 6.0;
    for (int i = 0; i < 42; i++) {
        st.v[i] += h6 * (k1.v[i] + 2.0 * k2.v[i] + 2.0 * k3.v[i] + k4.v[i]);
    }
}

fn bool propagate_half_period(
    double mu,
    State42* st,
    double dt_base,
    double t_max,
    double* half_t_out,
    JacobiTracker* tr
) {
    double t = 0.0;
    tracker_init(tr, jacobi_constant(mu, &st.v[0]));

    double prev_y = st.v[1];
    State42 prev = *st;
    int max_steps = (int)(t_max / dt_base) + 10;

    for (int step = 0; step < max_steps; step++) {
        prev = *st;
        prev_y = st.v[1];
        rk4_step_42(mu, st, dt_base);
        t += dt_base;
        tracker_record(tr, jacobi_constant(mu, &st.v[0]));

        if (t > 0.25 && ((prev_y > 0.0 && st.v[1] <= 0.0) || (prev_y < 0.0 && st.v[1] >= 0.0))) {
            // Interpolate initial sub-step and refine y(t) == 0 via Newton steps
            double frac = -prev_y / (st.v[1] - prev_y);
            *st = prev;
            double dt_rem = frac * dt_base;
            rk4_step_42(mu, st, dt_rem);
            double t_cross = (t - dt_base) + dt_rem;

            for (int it = 0; it < 5; it++) {
                double vy = st.v[4];
                if (mem::m_fabs(vy) < 1e-14) break;
                double corr = -st.v[1] / vy;
                rk4_step_42(mu, st, corr);
                t_cross += corr;
                if (mem::m_fabs(st.v[1]) < 1e-13) break;
            }
            tracker_record(tr, jacobi_constant(mu, &st.v[0]));
            *half_t_out = t_cross;
            return true;
        }
    }
    return false;
}
