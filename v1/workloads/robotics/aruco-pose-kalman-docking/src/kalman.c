#include "kalman.h"
#include "linalg.h"

void kalman_init(PoseKalman12 *kf, const double pose6[6]) {
    for (int i = 0; i < 6; i++) {
        kf->x[i] = pose6[i];
        kf->x[i + 6] = 0.0;
    }
    mat_zero(kf->P, 12, 12);
    for (int i = 0; i < 6; i++) kf->P[i * 12 + i] = 0.02;
    for (int i = 6; i < 12; i++) kf->P[i * 12 + i] = 0.25;
}

void kalman_predict(PoseKalman12 *kf, double dt) {
    double F[144], FP[144], P_next[144];
    mat_eye(F, 12);
    for (int i = 0; i < 6; i++) F[i * 12 + (i + 6)] = dt;

    // x = F * x
    for (int i = 0; i < 6; i++) kf->x[i] += dt * kf->x[i + 6];

    // P = F * P * F^T + Q
    mat_mul(F, kf->P, FP, 12, 12, 12);
    mat_mul_abt(FP, F, P_next, 12, 12, 12);

    double q_pos = 0.002 * dt;
    double q_vel = 0.08 * dt;
    for (int i = 0; i < 6; i++) P_next[i * 12 + i] += q_pos;
    for (int i = 6; i < 12; i++) P_next[i * 12 + i] += q_vel;

    for (int i = 0; i < 144; i++) kf->P[i] = P_next[i];
}

bool kalman_update(PoseKalman12 *kf, const double meas6[6]) {
    // H = [I_6  0_6] (6 x 12)
    double y[6];
    for (int i = 0; i < 6; i++) y[i] = meas6[i] - kf->x[i];

    // S = H * P * H^T + R (top-left 6x6 of P + measurement noise R)
    double S[36], S_inv[36];
    for (int r = 0; r < 6; r++) {
        for (int c = 0; c < 6; c++) {
            S[r * 6 + c] = kf->P[r * 12 + c];
        }
        S[r * 6 + r] += (r < 3) ? 0.0004 : 0.0009;
    }
    if (!invert_matrix(6, S, S_inv)) return false;

    // K = P * H^T * S^{-1} (12 x 6) -> P * H^T is first 6 columns of P
    double PHt[12 * 6], K[12 * 6];
    for (int r = 0; r < 12; r++) {
        for (int c = 0; c < 6; c++) {
            PHt[r * 6 + c] = kf->P[r * 12 + c];
        }
    }
    mat_mul(PHt, S_inv, K, 12, 6, 6);

    // x = x + K * y
    for (int r = 0; r < 12; r++) {
        double dx = 0.0;
        for (int c = 0; c < 6; c++) dx += K[r * 6 + c] * y[c];
        kf->x[r] += dx;
    }

    // Joseph covariance update: P = (I - K H) P (I - K H)^T + K R K^T
    double IKH[144], tmp[144], P_new[144];
    mat_eye(IKH, 12);
    for (int r = 0; r < 12; r++) {
        for (int c = 0; c < 6; c++) {
            IKH[r * 12 + c] -= K[r * 6 + c];
        }
    }
    mat_mul(IKH, kf->P, tmp, 12, 12, 12);
    mat_mul_abt(tmp, IKH, P_new, 12, 12, 12);

    // Add K * R * K^T
    for (int r = 0; r < 12; r++) {
        for (int c = 0; c < 12; c++) {
            double krk = 0.0;
            for (int k = 0; k < 6; k++) {
                double r_diag = (k < 3) ? 0.0004 : 0.0009;
                krk += K[r * 6 + k] * r_diag * K[c * 6 + k];
            }
            kf->P[r * 12 + c] = P_new[r * 12 + c] + krk;
        }
    }
    return true;
}
