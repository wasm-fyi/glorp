module dynamics;

import math;
import arm_model;

struct MassMatrix6 {
    double[36] m;
}

// Recursive Newton-Euler Algorithm (RNEA) computing inverse dynamics tau = M(q)*qdd + C(q,qd)*qd + g(q).
fn void rnea_inverse_dynamics(
    arm_model::RobotArm* arm,
    double[6]* q,
    double[6]* qd,
    double[6]* qdd,
    double gravity_z,
    double[6]* tau_out
) {
    math::Mat3[6] rot_parent_to_i;
    math::Vec3[6] w;
    math::Vec3[6] wd;
    math::Vec3[6] vd;
    math::Vec3[6] vc;

    math::Vec3 w_prev = { 0.0, 0.0, 0.0 };
    math::Vec3 wd_prev = { 0.0, 0.0, 0.0 };
    math::Vec3 vd_prev = { 0.0, 0.0, gravity_z }; // Base accelerates upward at +g to model gravity

    // Forward kinematics & acceleration sweep (base -> end-effector)
    for (int i = 0; i < arm_model::DOF; i++) {
        arm_model::LinkParams* lp = &arm.links[i];
        math::Mat3 r_p_i = arm_model::joint_rot_matrix(lp, (*q)[i]);
        rot_parent_to_i[i] = r_p_i;
        math::Vec3 z = arm_model::joint_axis_vec(lp.joint_axis);

        // Rotate parent velocities/accelerations into link i frame (R^T * v)
        math::Vec3 w_base = math::m3_tmul_v3(r_p_i, w_prev);
        math::Vec3 wd_base = math::m3_tmul_v3(r_p_i, wd_prev);

        math::Vec3 w_i = math::v3_add(w_base, math::v3_scale(z, (*qd)[i]));
        math::Vec3 wd_i = math::v3_add(
            math::v3_add(wd_base, math::v3_cross(w_base, math::v3_scale(z, (*qd)[i]))),
            math::v3_scale(z, (*qdd)[i])
        );

        // Linear acceleration of origin i in parent frame, then rotated into link i frame
        math::Vec3 acc_off = math::v3_add(
            vd_prev,
            math::v3_add(
                math::v3_cross(wd_prev, lp.offset),
                math::v3_cross(w_prev, math::v3_cross(w_prev, lp.offset))
            )
        );
        math::Vec3 vd_i = math::m3_tmul_v3(r_p_i, acc_off);

        // Linear acceleration of link i COM in link i frame
        math::Vec3 vc_i = math::v3_add(
            vd_i,
            math::v3_add(
                math::v3_cross(wd_i, lp.com),
                math::v3_cross(w_i, math::v3_cross(w_i, lp.com))
            )
        );

        w[i] = w_i;
        wd[i] = wd_i;
        vd[i] = vd_i;
        vc[i] = vc_i;

        w_prev = w_i;
        wd_prev = wd_i;
        vd_prev = vd_i;
    }

    // Backward wrench sweep (end-effector -> base)
    math::Vec3 f_next = { 0.0, 0.0, 0.0 };
    math::Vec3 n_next = { 0.0, 0.0, 0.0 };

    for (int i = arm_model::DOF - 1; i >= 0; i--) {
        arm_model::LinkParams* lp = &arm.links[i];
        math::Vec3 f_inertial = math::v3_scale(vc[i], lp.mass);
        math::Vec3 i_wd = math::m3_mul_v3(lp.inertia, wd[i]);
        math::Vec3 i_w = math::m3_mul_v3(lp.inertia, w[i]);
        math::Vec3 n_inertial = math::v3_add(i_wd, math::v3_cross(w[i], i_w));

        math::Vec3 f_child = { 0.0, 0.0, 0.0 };
        math::Vec3 n_child = { 0.0, 0.0, 0.0 };
        if (i < arm_model::DOF - 1) {
            math::Mat3 r_next = rot_parent_to_i[i + 1];
            f_child = math::m3_mul_v3(r_next, f_next);
            n_child = math::v3_add(
                math::m3_mul_v3(r_next, n_next),
                math::v3_cross(arm.links[i + 1].offset, f_child)
            );
        }

        math::Vec3 f_i = math::v3_add(f_inertial, f_child);
        math::Vec3 n_i = math::v3_add(
            math::v3_add(n_inertial, n_child),
            math::v3_cross(lp.com, f_inertial)
        );

        math::Vec3 z = arm_model::joint_axis_vec(lp.joint_axis);
        (*tau_out)[i] = math::v3_dot(n_i, z);

        f_next = f_i;
        n_next = n_i;
    }
}

// Compute nonlinear bias vector h(q, qd) = C(q, qd)*qd + g(q) and SPD mass matrix M(q).
fn void compute_manipulator_matrices(
    arm_model::RobotArm* arm,
    double[6]* q,
    double[6]* qd,
    MassMatrix6* m_out,
    double[6]* h_out
) {
    double[6] zero6 = { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 };
    rnea_inverse_dynamics(arm, q, qd, &zero6, 9.81, h_out);

    // M[:, j] = RNEA(q, 0, e_j, g=0)
    double[6] qdd_unit;
    double[6] col;
    for (int j = 0; j < arm_model::DOF; j++) {
        for (int k = 0; k < 6; k++) { qdd_unit[k] = (k == j) ? 1.0 : 0.0; }
        rnea_inverse_dynamics(arm, q, &zero6, &qdd_unit, 0.0, &col);
        for (int r = 0; r < 6; r++) {
            m_out.m[r * 6 + j] = col[r];
        }
    }
}

// Cholesky L * L^T solver for 6x6 symmetric positive definite M(q) * x = b.
fn bool solve_spd_6x6(MassMatrix6* mat, double[6]* b, double[6]* x_out) {
    double[36] l;
    math::memset(&l[0], 0, 36 * 8);

    for (int i = 0; i < 6; i++) {
        for (int j = 0; j <= i; j++) {
            double sum = 0.5 * (mat.m[i * 6 + j] + mat.m[j * 6 + i]);
            for (int k = 0; k < j; k++) {
                sum -= l[i * 6 + k] * l[j * 6 + k];
            }
            if (i == j) {
                if (sum <= 1e-12) return false;
                l[i * 6 + j] = math::sqrt_d(sum);
            } else {
                l[i * 6 + j] = sum / l[j * 6 + j];
            }
        }
    }

    double[6] y;
    for (int i = 0; i < 6; i++) {
        double sum = (*b)[i];
        for (int k = 0; k < i; k++) { sum -= l[i * 6 + k] * y[k]; }
        y[i] = sum / l[i * 6 + i];
    }

    for (int i = 5; i >= 0; i--) {
        double sum = y[i];
        for (int k = i + 1; k < 6; k++) { sum -= l[k * 6 + i] * (*x_out)[k]; }
        (*x_out)[i] = sum / l[i * 6 + i];
    }
    return true;
}

fn bool forward_dynamics(
    arm_model::RobotArm* arm,
    double[6]* q,
    double[6]* qd,
    double[6]* tau,
    double[6]* qdd_out
) {
    MassMatrix6 m;
    double[6] h;
    compute_manipulator_matrices(arm, q, qd, &m, &h);

    double[6] rhs;
    for (int i = 0; i < 6; i++) {
        rhs[i] = (*tau)[i] - h[i] - arm.links[i].damping * (*qd)[i];
    }
    return solve_spd_6x6(&m, &rhs, qdd_out);
}
