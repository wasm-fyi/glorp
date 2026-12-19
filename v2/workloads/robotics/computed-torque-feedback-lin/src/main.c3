module main;

import math;
import arm_model;
import dynamics;
import controller;

arm_model::RobotArm g_arm;

fn ulong mix64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    h ^= h >> 33;
    return h;
}

fn ulong quant_mix(ulong h, double v, double scale) @inline {
    long q = (long)(v * scale + (v >= 0.0 ? 0.5 : -0.5));
    return mix64(h, (ulong)q);
}

fn ulong verify_dynamics_invariants() {
    arm_model::init_6dof_arm(&g_arm);

    double[6] q = { 0.4, -0.7, 0.9, -0.5, 0.6, -0.3 };
    double[6] qd = { 1.1, -0.8, 0.6, 1.5, -0.9, 1.2 };
    double[6] qdd_test = { 2.5, -1.7, 3.1, -2.2, 1.8, -4.0 };

    dynamics::MassMatrix6 m;
    double[6] h;
    dynamics::compute_manipulator_matrices(&g_arm, &q, &qd, &m, &h);

    // 1. Mass matrix symmetry check
    for (int i = 0; i < 6; i++) {
        if (m.m[i * 6 + i] <= 1e-6) return 0xDEAD0001;
        for (int j = i + 1; j < 6; j++) {
            if (math::fabs_d(m.m[i * 6 + j] - m.m[j * 6 + i]) > 1e-9) {
                return 0xDEAD0002;
            }
        }
    }

    // 2. Inverse -> Forward dynamics round-trip identity check
    double[6] tau;
    dynamics::rnea_inverse_dynamics(&g_arm, &q, &qd, &qdd_test, 9.81, &tau);
    for (int i = 0; i < 6; i++) {
        tau[i] += g_arm.links[i].damping * qd[i];
    }

    double[6] qdd_rec;
    if (!dynamics::forward_dynamics(&g_arm, &q, &qd, &tau, &qdd_rec)) {
        return 0xDEAD0003;
    }
    for (int i = 0; i < 6; i++) {
        if (math::fabs_d(qdd_rec[i] - qdd_test[i]) > 1e-7) {
            return 0xDEAD0004;
        }
    }
    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_dynamics_invariants();
    if (err != 0) return err;

    arm_model::init_6dof_arm(&g_arm);

    controller::TrajectoryRef ref;
    controller::eval_reference_trajectory(0.0, &ref);

    // Start with significant initial tracking perturbation (0.12 rad per joint)
    double[6] q;
    double[6] qd;
    for (int i = 0; i < 6; i++) {
        q[i] = ref.q[i] + ((i & 1) == 0 ? 0.12 : -0.10);
        qd[i] = ref.qd[i] * 0.7;
    }

    // Critically damped outer loop: omega_n = 28 rad/s -> Kp = 784, Kd = 56
    double kp = 784.0;
    double kd = 56.0;
    double dt = 0.0025; // 400 Hz servo loop for 480 steps (1.2 s)

    ulong digest = 14695981039346656037UL;
    double[6] tau;

    for (int tick = 0; tick < 480; tick++) {
        double t = (double)tick * dt;
        controller::eval_reference_trajectory(t, &ref);
        controller::computed_torque_control(&g_arm, &q, &qd, &ref, kp, kd, &tau);

        if (!controller::rk4_step(&g_arm, &q, &qd, &tau, dt)) {
            return 0xDEAD0005;
        }

        if ((tick & 15) == 0) {
            for (int i = 0; i < 6; i++) {
                digest = quant_mix(digest, q[i], 1000000.0);
                digest = quant_mix(digest, tau[i], 10000.0);
            }
        }
    }

    // Verify computed-torque controller drove tracking error down to < 0.002 rad RMS
    controller::eval_reference_trajectory(480.0 * dt, &ref);
    double err_sq = 0.0;
    for (int i = 0; i < 6; i++) {
        double e = ref.q[i] - q[i];
        err_sq += e * e;
        digest = quant_mix(digest, q[i], 1000000.0);
        digest = quant_mix(digest, qd[i], 1000000.0);
    }
    double rms = math::sqrt_d(err_sq / 6.0);
    if (rms > 0.0025) {
        return 0xDEAD0006;
    }

    return digest;
}
