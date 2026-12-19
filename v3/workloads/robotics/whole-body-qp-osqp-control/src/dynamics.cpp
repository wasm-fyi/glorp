#include "wbc.hpp"

void wbc_init_state(RobotState *st, int32_t phase) {
    memset(st, 0, sizeof(*st));
    st->com_pos[0] = 0.0;
    st->com_pos[1] = (phase == 2) ? 0.045 : 0.0;
    st->com_pos[2] = 0.58;

    // 4 contact points: FL, FR, RL, RR (quadruped / bipedal stance)
    st->foot_pos[0][0] =  0.22; st->foot_pos[0][1] =  0.14; st->foot_pos[0][2] = 0.0;
    st->foot_pos[1][0] =  0.22; st->foot_pos[1][1] = -0.14; st->foot_pos[1][2] = 0.0;
    st->foot_pos[2][0] = -0.22; st->foot_pos[2][1] =  0.14; st->foot_pos[2][2] = 0.0;
    st->foot_pos[3][0] = -0.22; st->foot_pos[3][1] = -0.14; st->foot_pos[3][2] = 0.0;

    for (int i = 0; i < 4; i++) st->foot_in_contact[i] = 1;
    if (phase == 1) {
        // 3-leg stance while front-left swings / shifts load
        st->foot_in_contact[0] = 0;
    } else if (phase == 2) {
        // Bipedal rear-leg balance mode (front limbs raised for manipulation)
        st->foot_in_contact[0] = 0;
        st->foot_in_contact[1] = 0;
    }

    for (int i = 0; i < WBC_NV; i++) {
        st->q[i] = 0.05 * sin(0.3 * (i + 1) + 0.4 * phase);
        st->qd[i] = 0.02 * cos(0.5 * (i + 1));
    }
    st->q[2] = st->com_pos[2];
    st->ee_pos[0] = 0.42;
    st->ee_pos[1] = 0.08;
    st->ee_pos[2] = 0.85;
}

void wbc_update_task(const RobotState *st, WbcTask *task, int32_t tick) {
    double t = tick * 0.02;
    task->com_ref[0] = 0.03 * sin(2.2 * t);
    task->com_ref[1] = (!st->foot_in_contact[0] && !st->foot_in_contact[1])
                         ? 0.02 * sin(1.7 * t)
                         : -0.025 * (1 - st->foot_in_contact[0]);
    task->com_ref[2] = 0.58 + 0.015 * cos(3.0 * t);

    task->com_vel_ref[0] = 0.066 * cos(2.2 * t);
    task->com_vel_ref[1] = 0.03 * sin(1.7 * t);
    task->com_vel_ref[2] = -0.045 * sin(3.0 * t);

    task->rpy_ref[0] = 0.02 * sin(1.5 * t);
    task->rpy_ref[1] = 0.03 * cos(1.2 * t);
    task->rpy_ref[2] = 0.0;

    task->ee_ref[0] = 0.45 + 0.06 * sin(2.5 * t);
    task->ee_ref[1] = 0.10 + 0.08 * cos(1.9 * t);
    task->ee_ref[2] = 0.88 + 0.05 * sin(3.1 * t);

    for (int i = 0; i < WBC_NV; i++) {
        task->q_posture[i] = 0.04 * sin(0.2 * i + t);
    }
    // External push disturbance around ticks 12..18
    double push = (tick >= 12 && tick <= 18) ? 35.0 * sin((tick - 11) * 0.45) : 0.0;
    task->ext_wrench[0] = push;
    task->ext_wrench[1] = 0.5 * push;
    task->ext_wrench[2] = 0.0;
    task->ext_wrench[3] = 0.0;
    task->ext_wrench[4] = 0.15 * push;
    task->ext_wrench[5] = 0.0;

    task->mu_friction = 0.65;
    task->fz_min = 15.0;
    task->fz_max = 420.0;
}

static inline void add_weighted_jtwj(double *P, double *q_grad, const double *J,
                                     const double *e_des, int32_t rows, int32_t cols,
                                     double w) {
    // P += w * J^T J, q_grad -= w * J^T e_des
    for (int i = 0; i < cols; i++) {
        double gsum = 0.0;
        for (int r = 0; r < rows; r++) {
            gsum += J[r * cols + i] * e_des[r];
        }
        q_grad[i] -= w * gsum;
        for (int j = i; j < cols; j++) {
            double s = 0.0;
            for (int r = 0; r < rows; r++) {
                s += J[r * cols + i] * J[r * cols + j];
            }
            double val = w * s;
            P[i * WBC_N + j] += val;
            if (i != j) P[j * WBC_N + i] += val;
        }
    }
}

void wbc_build_qp(const RobotState *st, const WbcTask *task, WbcQpProblem *qp) {
    memset(qp, 0, sizeof(*qp));

    const double total_mass = 36.0;
    const double gravity = 9.81;

    // 1. Construct SPD joint-space mass matrix M (18x18) & Coriolis/gravity h_bias
    for (int i = 0; i < WBC_NV; i++) {
        double diag = (i < 3) ? total_mass : ((i < 6) ? 2.4 + 0.3 * i : 0.45 + 0.05 * (i - 6));
        qp->M_mat[i * WBC_NV + i] = diag;
        // Limb-to-base inertial coupling
        if (i >= 6) {
            double coup = 0.18 * cos(st->q[i]);
            qp->M_mat[i * WBC_NV + (i % 3)] = coup;
            qp->M_mat[(i % 3) * WBC_NV + i] = coup;
            if (i + 1 < WBC_NV) {
                qp->M_mat[i * WBC_NV + (i + 1)] = 0.06;
                qp->M_mat[(i + 1) * WBC_NV + i] = 0.06;
            }
        }
        qp->h_bias[i] = 0.25 * st->qd[i] + 0.4 * sin(st->q[i]);
    }
    qp->h_bias[2] += total_mass * gravity; // Vertical gravity on base-z
    for (int i = 0; i < 6; i++) {
        qp->h_bias[i] -= task->ext_wrench[i];
    }

    // 2. Task 1: Centroidal CoM PD acceleration tracking (rows=3, cols=18)
    double J_com[3 * WBC_NV];
    memset(J_com, 0, sizeof(J_com));
    for (int c = 0; c < 3; c++) {
        J_com[c * WBC_NV + c] = 1.0;
        for (int j = 6; j < WBC_NV; j++) {
            J_com[c * WBC_NV + j] = 0.03 * cos(st->q[j] + 0.7 * c);
        }
    }
    double com_acc_des[3];
    for (int c = 0; c < 3; c++) {
        com_acc_des[c] = 85.0 * (task->com_ref[c] - st->com_pos[c]) +
                         18.0 * (task->com_vel_ref[c] - st->com_vel[c]);
    }
    add_weighted_jtwj(qp->P, qp->q, J_com, com_acc_des, 3, WBC_NV, 140.0);

    // 3. Task 2: Torso orientation stabilization (rows=3, cols=18)
    double J_ori[3 * WBC_NV];
    memset(J_ori, 0, sizeof(J_ori));
    for (int c = 0; c < 3; c++) {
        J_ori[c * WBC_NV + 3 + c] = 1.0;
    }
    double ori_acc_des[3];
    for (int c = 0; c < 3; c++) {
        ori_acc_des[c] = 95.0 * (task->rpy_ref[c] - st->base_rpy[c]) - 16.0 * st->base_omega[c];
    }
    add_weighted_jtwj(qp->P, qp->q, J_ori, ori_acc_des, 3, WBC_NV, 90.0);

    // 4. Task 3: 6-DOF Arm end-effector manipulation tracking (rows=3, cols=18)
    double J_ee[3 * WBC_NV];
    memset(J_ee, 0, sizeof(J_ee));
    for (int c = 0; c < 3; c++) {
        J_ee[c * WBC_NV + c] = 0.4;
        for (int j = 12; j < WBC_NV; j++) {
            J_ee[c * WBC_NV + j] = 0.25 * sin(st->q[j] + 0.6 * c + 0.3 * j);
        }
    }
    double ee_acc_des[3];
    for (int c = 0; c < 3; c++) {
        ee_acc_des[c] = 60.0 * (task->ee_ref[c] - st->ee_pos[c]);
    }
    add_weighted_jtwj(qp->P, qp->q, J_ee, ee_acc_des, 3, WBC_NV, 55.0);

    // 5. Task 4: Whole-body joint posture & velocity damping + contact force regularization
    for (int i = 0; i < WBC_NV; i++) {
        double w_reg = (i < 6) ? 0.2 : 2.5;
        double qdd_post = 16.0 * (task->q_posture[i] - st->q[i]) - 6.0 * st->qd[i];
        qp->P[i * WBC_N + i] += w_reg;
        qp->q[i] -= w_reg * qdd_post;
    }
    for (int f = 0; f < WBC_NF; f++) {
        int idx = WBC_NV + f;
        double w_f = (f % 3 == 2) ? 0.004 : 0.012;
        qp->P[idx * WBC_N + idx] += w_f;
        if (f % 3 == 2) {
            int active_legs = st->foot_in_contact[0] + st->foot_in_contact[1] +
                              st->foot_in_contact[2] + st->foot_in_contact[3];
            double fz_ref = st->foot_in_contact[f / 3]
                                ? (total_mass * gravity / (active_legs > 0 ? active_legs : 1))
                                : 0.0;
            qp->q[idx] -= w_f * fz_ref;
        }
    }

    // 6. Constraints A x in [l, u] (46 rows)
    int row = 0;

    // Rows 0..5: Floating-base centroidal Newton-Euler momentum balance:
    //   M_base * qdd - sum_k G_k * f_k = -h_base
    for (int r = 0; r < 6; r++) {
        for (int c = 0; c < WBC_NV; c++) {
            qp->A[row * WBC_N + c] = qp->M_mat[r * WBC_NV + c];
        }
        for (int k = 0; k < 4; k++) {
            double rx = st->foot_pos[k][0] - st->com_pos[0];
            double ry = st->foot_pos[k][1] - st->com_pos[1];
            double rz = st->foot_pos[k][2] - st->com_pos[2];
            int foff = WBC_NV + 3 * k;
            if (r < 3) {
                qp->A[row * WBC_N + foff + r] = -1.0;
            } else if (r == 3) {
                // tau_x = ry * fz - rz * fy  -> negated on LHS
                qp->A[row * WBC_N + foff + 1] =  rz;
                qp->A[row * WBC_N + foff + 2] = -ry;
            } else if (r == 4) {
                // tau_y = rz * fx - rx * fz
                qp->A[row * WBC_N + foff + 0] = -rz;
                qp->A[row * WBC_N + foff + 2] =  rx;
            } else {
                // tau_z = rx * fy - ry * fx
                qp->A[row * WBC_N + foff + 0] =  ry;
                qp->A[row * WBC_N + foff + 1] = -rx;
            }
        }
        qp->l[row] = -qp->h_bias[r];
        qp->u[row] = -qp->h_bias[r];
        row++;
    }

    // Rows 6..25 (20 rows): Contact friction pyramid & normal force bounds for 4 feet (5 rows each)
    double mu = task->mu_friction;
    for (int k = 0; k < 4; k++) {
        int foff = WBC_NV + 3 * k;
        double fmin = st->foot_in_contact[k] ? task->fz_min : 0.0;
        double fmax = st->foot_in_contact[k] ? task->fz_max : 0.0;

        // fx - mu * fz <= 0
        qp->A[row * WBC_N + foff + 0] = 1.0;
        qp->A[row * WBC_N + foff + 2] = -mu;
        qp->l[row] = -1e9;
        qp->u[row] = 0.0;
        row++;

        // -fx - mu * fz <= 0
        qp->A[row * WBC_N + foff + 0] = -1.0;
        qp->A[row * WBC_N + foff + 2] = -mu;
        qp->l[row] = -1e9;
        qp->u[row] = 0.0;
        row++;

        // fy - mu * fz <= 0
        qp->A[row * WBC_N + foff + 1] = 1.0;
        qp->A[row * WBC_N + foff + 2] = -mu;
        qp->l[row] = -1e9;
        qp->u[row] = 0.0;
        row++;

        // -fy - mu * fz <= 0
        qp->A[row * WBC_N + foff + 1] = -1.0;
        qp->A[row * WBC_N + foff + 2] = -mu;
        qp->l[row] = -1e9;
        qp->u[row] = 0.0;
        row++;

        // fmin <= fz <= fmax
        qp->A[row * WBC_N + foff + 2] = 1.0;
        qp->l[row] = fmin;
        qp->u[row] = fmax;
        row++;
    }

    // Rows 26..33 (8 rows): Leg joint acceleration limits / stance contact kinematics
    for (int i = 6; i < 14; i++) {
        qp->A[row * WBC_N + i] = 1.0;
        if (i < 10 && st->foot_in_contact[i - 6]) {
            // Stance leg kinematic damping
            qp->l[row] = -12.0;
            qp->u[row] =  12.0;
        } else {
            qp->l[row] = -28.0;
            qp->u[row] =  28.0;
        }
        row++;
    }

    // Rows 34..45 (12 rows): Joint actuator torque limits tau = M_act * qdd - J_c^T f + h_act in [tau_min, tau_max]
    for (int j = 6; j < WBC_NV; j++) {
        for (int c = 0; c < WBC_NV; c++) {
            qp->A[row * WBC_N + c] = qp->M_mat[j * WBC_NV + c];
        }
        for (int f = 0; f < WBC_NF; f++) {
            // Contact moment-arm Jacobian transpose coupling
            qp->A[row * WBC_N + WBC_NV + f] = -0.14 * cos(st->q[j] + 0.4 * f);
        }
        double tmax = (j < 14) ? 145.0 : 85.0;
        qp->l[row] = -tmax - qp->h_bias[j];
        qp->u[row] =  tmax - qp->h_bias[j];
        row++;
    }
}

void wbc_integrate_state(RobotState *st, const double *x_sol, double dt) {
    for (int c = 0; c < 3; c++) {
        st->com_vel[c] += x_sol[c] * dt;
        st->com_pos[c] += st->com_vel[c] * dt;
        st->base_omega[c] += x_sol[3 + c] * dt;
        st->base_rpy[c] += st->base_omega[c] * dt;
    }
    for (int i = 0; i < WBC_NV; i++) {
        st->qd[i] += x_sol[i] * dt;
        st->q[i] += st->qd[i] * dt;
    }
    for (int c = 0; c < 3; c++) {
        double delta = 0.0;
        for (int j = 12; j < WBC_NV; j++) {
            delta += 0.22 * sin(st->q[j] + 0.5 * c) * x_sol[j] * dt;
        }
        st->ee_pos[c] += delta + 0.4 * st->com_vel[c] * dt;
    }
}
