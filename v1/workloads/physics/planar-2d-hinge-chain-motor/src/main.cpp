#include "linkage.hpp"
#include "glorp_shim.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>

using namespace glorp_phys;

namespace {

constexpr double G_EARTH = 9.80665;

void hash_double(XXH64_state_t *h, double val, double scale) {
    double s = val * scale;
    if (s > 9.0e15) s = 9.0e15;
    if (s < -9.0e15) s = -9.0e15;
    const int64_t q = static_cast<int64_t>(s >= 0.0 ? s + 0.5 : s - 0.5);
    XXH64_update(h, &q, sizeof(q));
}

bool verify_analytical_2link() {
    // Verify RNEA against closed-form Lagrangian 2-link planar manipulator equation:
    // tau2 = I2*(qdd1+qdd2) + m2*lc2^2*(qdd1+qdd2) + m2*L1*lc2*(c2*qdd1 + s2*qd1^2) + m2*g*lc2*cos(q1+q2)
    // tau1 = ...
    LinkageState *st = create_linkage(2);
    st->links[0] = LinkParams{1.2, 0.55, 3.4, 0.42, 0.0, 0.0, 200.0};
    st->links[1] = LinkParams{0.9, 0.40, 2.1, 0.18, 0.0, 0.0, 150.0};

    const double q1 = 0.65, q2 = -0.82;
    const double qd1 = 1.35, qd2 = -1.90;
    const double qdd1 = 2.40, qdd2 = -3.10;

    st->q[0] = q1;   st->q[1] = q2;
    st->qd[0] = qd1; st->qd[1] = qd2;
    st->qdd[0] = qdd1; st->qdd[1] = qdd2;

    forward_kinematics(st, Vec2{0.0, 0.0}, Vec2{0.0, 0.0});
    inverse_dynamics_rnea(st, G_EARTH);

    const double L1 = st->links[0].length;
    const double lc1 = st->links[0].com, lc2 = st->links[1].com;
    const double m1 = st->links[0].mass, m2 = st->links[1].mass;
    const double I1 = st->links[0].inertia, I2 = st->links[1].inertia;

    const double c2 = cos(q2);
    const double s2 = sin(q2);
    const double c1 = cos(q1);
    const double c12 = cos(q1 + q2);

    const double M11 = I1 + I2 + m1 * lc1 * lc1 + m2 * (L1 * L1 + lc2 * lc2 + 2.0 * L1 * lc2 * c2);
    const double M12 = I2 + m2 * (lc2 * lc2 + L1 * lc2 * c2);
    const double M22 = I2 + m2 * lc2 * lc2;

    const double h = -m2 * L1 * lc2 * s2;
    const double C1 = h * (2.0 * qd1 * qd2 + qd2 * qd2);
    const double C2 = -h * qd1 * qd1;

    const double G1 = (m1 * lc1 + m2 * L1) * G_EARTH * c1 + m2 * lc2 * G_EARTH * c12;
    const double G2 = m2 * lc2 * G_EARTH * c12;

    const double tau1_ref = M11 * qdd1 + M12 * qdd2 + C1 + G1;
    const double tau2_ref = M12 * qdd1 + M22 * qdd2 + C2 + G2;

    if (fabs(st->tau_rnea[0] - tau1_ref) > 1.0e-10) return false;
    if (fabs(st->tau_rnea[1] - tau2_ref) > 1.0e-10) return false;

    solve_tridiagonal_motor_coupling(st, 0.15);
    if (compute_tridiagonal_residual(st) > 1.0e-11) return false;

    return true;
}

void run_manipulator_scenario(XXH64_state_t *hasher) {
    // 6-DOF industrial arm executing a quintic pick-and-place trajectory with end-effector contact force
    constexpr int N = 6;
    LinkageState *st = create_linkage(N);
    for (int i = 0; i < N; ++i) {
        const double scale = 1.0 - 0.11 * i;
        st->links[i] = LinkParams{
            0.48 * scale,
            0.22 * scale,
            4.2 * scale,
            0.09 * scale * scale,
            0.18 * scale,
            0.025 * scale,
            120.0 * scale
        };
    }

    constexpr int STEPS = 320;
    constexpr double DT = 0.005;
    for (int step = 0; step < STEPS; ++step) {
        const double u = static_cast<double>(step) / static_cast<double>(STEPS - 1);
        const double T = STEPS * DT;
        // Quintic time scaling s(u) = 10u^3 - 15u^4 + 6u^5
        const double u2 = u * u;
        const double u3 = u2 * u;
        const double s = 10.0 * u3 - 15.0 * u3 * u + 6.0 * u3 * u2;
        const double sd = (30.0 * u2 - 60.0 * u3 + 30.0 * u3 * u) / T;
        const double sdd = (60.0 * u - 180.0 * u2 + 120.0 * u3) / (T * T);

        for (int i = 0; i < N; ++i) {
            const double q0 = -0.35 + 0.18 * i;
            const double dq = (i % 2 == 0 ? 1.15 : -0.95) * (1.0 - 0.08 * i);
            st->q[i] = q0 + dq * s;
            st->qd[i] = dq * sd;
            st->qdd[i] = dq * sdd;
            st->ext_wrench[i] = Wrench2D{0.0, 0.0, 0.0};
        }

        // Contact force ramp at tip during middle 40% of trajectory (pushing/lifting payload)
        if (u > 0.30 && u < 0.70) {
            const double phase = (u - 0.30) / 0.40;
            const double pulse = sin(3.14159265358979323846 * phase);
            st->ext_wrench[N - 1] = Wrench2D{-18.0 * pulse, -42.0 * pulse, 2.4 * pulse};
        }

        forward_kinematics(st, Vec2{0.0, 0.0}, Vec2{0.0, 0.0});
        inverse_dynamics_rnea(st, G_EARTH);
        solve_tridiagonal_motor_coupling(st, 0.12);

        if ((step & 3) == 0) {
            double ke = 0.0, pe = 0.0;
            compute_energy(st, G_EARTH, &ke, &pe);
            hash_double(hasher, ke + pe, 1.0e5);
            for (int i = 0; i < N; ++i) {
                double tm = st->tau_motor[i];
                const double lim = st->links[i].torque_max;
                if (tm > lim) tm = lim;
                if (tm < -lim) tm = -lim;
                hash_double(hasher, tm, 1.0e5);
                hash_double(hasher, st->joint_force[i].x, 1.0e4);
                hash_double(hasher, st->joint_force[i].y, 1.0e4);
            }
        }
    }
}

void run_quadruped_leg_scenario(XXH64_state_t *hasher) {
    // 4-link planar quadruped leg (hip-thigh-knee-ankle-paw) under stance/swing gait
    constexpr int N = 4;
    LinkageState *st = create_linkage(N);
    st->links[0] = LinkParams{0.34, 0.15, 2.6, 0.032, 0.08, 0.015, 95.0};
    st->links[1] = LinkParams{0.32, 0.14, 1.8, 0.021, 0.06, 0.012, 75.0};
    st->links[2] = LinkParams{0.24, 0.11, 0.9, 0.008, 0.04, 0.008, 45.0};
    st->links[3] = LinkParams{0.10, 0.05, 0.35, 0.002, 0.02, 0.003, 25.0};

    constexpr int STEPS = 360;
    constexpr double DT = 0.004;
    for (int step = 0; step < STEPS; ++step) {
        const double t = step * DT;
        const double w = 8.5;
        for (int i = 0; i < N; ++i) {
            const double amp = 0.45 - 0.07 * i;
            const double ph = 0.7 * i;
            const double base = (i == 0) ? -1.15 : ((i == 1) ? -0.65 : 0.35);
            st->q[i] = base + amp * sin(w * t + ph);
            st->qd[i] = amp * w * cos(w * t + ph);
            st->qdd[i] = -amp * w * w * sin(w * t + ph);
            st->ext_wrench[i] = Wrench2D{0.0, 0.0, 0.0};
        }

        // Ground reaction force (GRF) during stance half-cycle (sin(wt) > 0)
        const double gait = sin(w * t);
        if (gait > 0.0) {
            const double fy_grf = 165.0 * gait * gait;
            const double fx_grf = -38.0 * cos(w * t) * gait;
            st->ext_wrench[N - 1] = Wrench2D{fx_grf, fy_grf, 0.4 * gait};
        }

        // Dynamic chassis heave acceleration
        const Vec2 base_acc{1.2 * cos(w * t), 2.4 * sin(2.0 * w * t)};
        forward_kinematics(st, Vec2{0.0, 0.75}, base_acc);
        inverse_dynamics_rnea(st, G_EARTH);
        solve_tridiagonal_motor_coupling(st, 0.08);

        if ((step % 3) == 0) {
            for (int i = 0; i < N; ++i) {
                hash_double(hasher, st->tau_motor[i], 1.0e5);
                hash_double(hasher, st->tau_rnea[i], 1.0e5);
            }
        }
    }
}

void run_snake_chain_scenario(XXH64_state_t *hasher) {
    // 10-link articulated serpentine linkage with traveling wave and mid-body contact
    constexpr int N = 10;
    LinkageState *st = create_linkage(N);
    for (int i = 0; i < N; ++i) {
        st->links[i] = LinkParams{0.20, 0.10, 0.85, 0.004, 0.03, 0.004, 30.0};
    }

    constexpr int STEPS = 200;
    constexpr double DT = 0.006;
    for (int step = 0; step < STEPS; ++step) {
        const double t = step * DT;
        const double w = 6.0;
        for (int i = 0; i < N; ++i) {
            const double ph = 0.55 * i;
            const double amp = 0.28 + 0.02 * i;
            st->q[i] = amp * sin(w * t - ph);
            st->qd[i] = amp * w * cos(w * t - ph);
            st->qdd[i] = -amp * w * w * sin(w * t - ph);
            st->ext_wrench[i] = (i == 4 || i == 9)
                ? Wrench2D{6.0 * sin(w * t), 9.5 * cos(w * t), 0.15}
                : Wrench2D{0.0, 0.0, 0.0};
        }

        forward_kinematics(st, Vec2{0.0, 0.0}, Vec2{0.5 * sin(w * t), 0.0});
        inverse_dynamics_rnea(st, G_EARTH);
        solve_tridiagonal_motor_coupling(st, 0.18);

        if (compute_tridiagonal_residual(st) > 1.0e-9) {
            hash_double(hasher, -99999.0, 1.0);
        }

        if ((step & 3) == 0) {
            hash_double(hasher, st->joint_pos[N].x, 1.0e5);
            hash_double(hasher, st->joint_pos[N].y, 1.0e5);
            for (int i = 0; i < N; ++i) {
                hash_double(hasher, st->tau_motor[i], 1.0e5);
            }
        }
    }
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_analytical_2link()) {
        return 0xDEAD000200000001ULL;
    }

    XXH64_state_t *hasher = XXH64_createState();
    XXH64_reset(hasher, 0x9E3779B97F4A7C15ULL);

    run_manipulator_scenario(hasher);
    run_quadruped_leg_scenario(hasher);
    run_snake_chain_scenario(hasher);

    const uint64_t digest = XXH64_digest(hasher);
    XXH64_freeState(hasher);
    return digest;
}
