module controller;

import math;
import arm_model;
import dynamics;

struct TrajectoryRef {
    double[6] q;
    double[6] qd;
    double[6] qdd;
}

struct ControlStats {
    double max_err_rad;
    double final_rms_err_rad;
    double total_control_effort;
    int ticks;
}

fn void eval_reference_trajectory(double t, TrajectoryRef* ref_out) {
    const double[6] AMP = { 0.85, 0.55, 0.65, 1.10, 0.70, 1.40 };
    const double[6] FREQ = { 2.2, 1.8, 2.7, 3.1, 2.4, 3.6 };
    const double[6] PHASE = { 0.0, 0.5, 1.1, -0.4, 0.8, 1.5 };
    const double[6] BIAS = { 0.1, -0.45, 0.75, 0.0, 0.35, -0.2 };

    for (int i = 0; i < 6; i++) {
        double w = FREQ[i];
        double s, c;
        math::sincos_d(w * t + PHASE[i], &s, &c);
        ref_out.q[i] = BIAS[i] + AMP[i] * s;
        ref_out.qd[i] = AMP[i] * w * c;
        ref_out.qdd[i] = -AMP[i] * w * w * s;
    }
}

// Computed-torque feedback linearization law: tau = M(q)*(qdd_ref + Kp*e + Kd*ed) + h(q, qd) + B*qd.
fn void computed_torque_control(
    arm_model::RobotArm* arm,
    double[6]* q,
    double[6]* qd,
    TrajectoryRef* ref,
    double kp,
    double kd,
    double[6]* tau_out
) {
    dynamics::MassMatrix6 m;
    double[6] h;
    dynamics::compute_manipulator_matrices(arm, q, qd, &m, &h);

    double[6] v;
    for (int i = 0; i < 6; i++) {
        double e = ref.q[i] - (*q)[i];
        double ed = ref.qd[i] - (*qd)[i];
        v[i] = ref.qdd[i] + kp * e + kd * ed;
    }

    for (int i = 0; i < 6; i++) {
        double mv = 0.0;
        for (int j = 0; j < 6; j++) {
            mv += m.m[i * 6 + j] * v[j];
        }
        double raw_tau = mv + h[i] + arm.links[i].damping * (*qd)[i];
        double lim = arm.links[i].torque_limit;
        (*tau_out)[i] = math::clamp_d(raw_tau, -lim, lim);
    }
}

fn bool rk4_step(
    arm_model::RobotArm* arm,
    double[6]* q,
    double[6]* qd,
    double[6]* tau,
    double dt
) {
    double[6] k1_q, k1_qd, k2_q, k2_qd, k3_q, k3_qd, k4_q, k4_qd;
    double[6] tmp_q, tmp_qd;

    for (int i = 0; i < 6; i++) { k1_q[i] = (*qd)[i]; }
    if (!dynamics::forward_dynamics(arm, q, qd, tau, &k1_qd)) return false;

    for (int i = 0; i < 6; i++) {
        tmp_q[i] = (*q)[i] + 0.5 * dt * k1_q[i];
        tmp_qd[i] = (*qd)[i] + 0.5 * dt * k1_qd[i];
        k2_q[i] = tmp_qd[i];
    }
    if (!dynamics::forward_dynamics(arm, &tmp_q, &tmp_qd, tau, &k2_qd)) return false;

    for (int i = 0; i < 6; i++) {
        tmp_q[i] = (*q)[i] + 0.5 * dt * k2_q[i];
        tmp_qd[i] = (*qd)[i] + 0.5 * dt * k2_qd[i];
        k3_q[i] = tmp_qd[i];
    }
    if (!dynamics::forward_dynamics(arm, &tmp_q, &tmp_qd, tau, &k3_qd)) return false;

    for (int i = 0; i < 6; i++) {
        tmp_q[i] = (*q)[i] + dt * k3_q[i];
        tmp_qd[i] = (*qd)[i] + dt * k3_qd[i];
        k4_q[i] = tmp_qd[i];
    }
    if (!dynamics::forward_dynamics(arm, &tmp_q, &tmp_qd, tau, &k4_qd)) return false;

    double sixth = dt / 6.0;
    for (int i = 0; i < 6; i++) {
        (*q)[i] += sixth * (k1_q[i] + 2.0 * k2_q[i] + 2.0 * k3_q[i] + k4_q[i]);
        (*qd)[i] += sixth * (k1_qd[i] + 2.0 * k2_qd[i] + 2.0 * k3_qd[i] + k4_qd[i]);
    }
    return true;
}
