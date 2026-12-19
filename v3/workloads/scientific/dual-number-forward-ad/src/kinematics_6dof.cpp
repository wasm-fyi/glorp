#include "hyperdual.hpp"

// 6-DOF articulated robot arm Denavit-Hartenberg parameters (meters, radians)
static constexpr double DH_A[6]     = { 0.0,  0.425, 0.392, 0.0,  0.0,  0.0 };
static constexpr double DH_D[6]     = { 0.162, 0.0,  0.0,   0.133, 0.100, 0.095 };
static constexpr double DH_ALPHA[6] = { 1.5707963267948966, 0.0, 0.0,
                                        1.5707963267948966, -1.5707963267948966, 0.0 };
static constexpr double Q_MIN[6]    = { -3.0, -2.5, -2.6, -3.0, -2.5, -3.1 };
static constexpr double Q_MAX[6]    = {  3.0,  2.5,  2.6,  3.0,  2.5,  3.1 };

static void mat4_mul_hd(const HDual A[16], const HDual B[16], HDual C[16]) {
    for (int i = 0; i < 4; i++) {
        for (int j = 0; j < 4; j++) {
            HDual s(0.0);
            for (int k = 0; k < 4; k++) {
                s = s + A[i * 4 + k] * B[k * 4 + j];
            }
            C[i * 4 + j] = s;
        }
    }
}

static void fk_6dof_hd(const HDual q[6], HDual T_out[16]) {
    HDual T[16];
    for (int i = 0; i < 16; i++) T[i] = HDual((i % 5 == 0) ? 1.0 : 0.0);

    for (int j = 0; j < 6; j++) {
        HDual ct = hd_cos(q[j]);
        HDual st = hd_sin(q[j]);
        double ca = cos(DH_ALPHA[j]);
        double sa = sin(DH_ALPHA[j]);
        double a = DH_A[j];
        double d = DH_D[j];

        HDual A[16];
        A[0]  = ct;             A[1]  = -ca * st;       A[2]  =  sa * st;       A[3]  = a * ct;
        A[4]  = st;             A[5]  =  ca * ct;       A[6]  = -sa * ct;       A[7]  = a * st;
        A[8]  = HDual(0.0);     A[9]  = HDual(sa);      A[10] = HDual(ca);      A[11] = HDual(d);
        A[12] = HDual(0.0);     A[13] = HDual(0.0);     A[14] = HDual(0.0);     A[15] = HDual(1.0);

        HDual next[16];
        mat4_mul_hd(T, A, next);
        for (int i = 0; i < 16; i++) T[i] = next[i];
    }
    for (int i = 0; i < 16; i++) T_out[i] = T[i];
}

double ik_eval_loss_hd(const HDual q[6], const IkTarget *target) {
    HDual T[16];
    fk_6dof_hd(q, T);

    HDual dx = T[3]  - HDual(target->p_des[0]);
    HDual dy = T[7]  - HDual(target->p_des[1]);
    HDual dz = T[11] - HDual(target->p_des[2]);
    HDual pos_err2 = dx * dx + dy * dy + dz * dz;

    // Frobenius rotation error ||R - R_des||_F^2 = 2 * tr(I - R_des^T R)
    HDual ori_err2(0.0);
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            HDual diff = T[r * 4 + c] - HDual(target->R_des[r * 3 + c]);
            ori_err2 = ori_err2 + diff * diff;
        }
    }

    // Smooth joint-limit soft barrier + posture regularization
    HDual reg(0.0);
    for (int j = 0; j < 6; j++) {
        HDual dq = q[j] - HDual(target->q_init[j]);
        reg = reg + HDual(0.002) * (dq * dq);

        HDual margin_lo = q[j] - HDual(Q_MIN[j]);
        HDual margin_hi = HDual(Q_MAX[j]) - q[j];
        reg = reg + HDual(1e-4) * hd_exp(-HDual(3.0) * margin_lo);
        reg = reg + HDual(1e-4) * hd_exp(-HDual(3.0) * margin_hi);
    }

    HDual loss = HDual(12.0) * pos_err2 + HDual(1.5) * ori_err2 + reg;
    return loss.f;
}

static HDual eval_loss_full_hd(const HDual q[6], const IkTarget *target, double *out_pos_err) {
    HDual T[16];
    fk_6dof_hd(q, T);

    HDual dx = T[3]  - HDual(target->p_des[0]);
    HDual dy = T[7]  - HDual(target->p_des[1]);
    HDual dz = T[11] - HDual(target->p_des[2]);
    HDual pos_err2 = dx * dx + dy * dy + dz * dz;
    if (out_pos_err) *out_pos_err = sqrt(pos_err2.f);

    HDual ori_err2(0.0);
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 3; c++) {
            HDual diff = T[r * 4 + c] - HDual(target->R_des[r * 3 + c]);
            ori_err2 = ori_err2 + diff * diff;
        }
    }

    HDual reg(0.0);
    for (int j = 0; j < 6; j++) {
        HDual dq = q[j] - HDual(target->q_init[j]);
        reg = reg + HDual(0.002) * (dq * dq);
        HDual margin_lo = q[j] - HDual(Q_MIN[j]);
        HDual margin_hi = HDual(Q_MAX[j]) - q[j];
        reg = reg + HDual(1e-4) * hd_exp(-HDual(3.0) * margin_lo);
        reg = reg + HDual(1e-4) * hd_exp(-HDual(3.0) * margin_hi);
    }

    return HDual(12.0) * pos_err2 + HDual(1.5) * ori_err2 + reg;
}

void ik_eval_grad_hess(const double q[6], const IkTarget *target,
                       double *out_loss, double grad[6], double hess[36],
                       double *out_pos_err) {
    HDual q_hd[6];
    for (int i = 0; i < 6; i++) {
        for (int j = i; j < 6; j++) {
            for (int k = 0; k < 6; k++) {
                q_hd[k] = HDual(q[k], (k == i) ? 1.0 : 0.0, (k == j) ? 1.0 : 0.0, 0.0);
            }
            double pe = 0.0;
            HDual res = eval_loss_full_hd(q_hd, target, (i == 0 && j == 0) ? &pe : nullptr);
            if (i == 0 && j == 0) {
                *out_loss = res.f;
                if (out_pos_err) *out_pos_err = pe;
            }
            if (i == j) {
                grad[i] = res.f1;
            }
            hess[i * 6 + j] = res.f12;
            hess[j * 6 + i] = res.f12;
        }
    }
}
