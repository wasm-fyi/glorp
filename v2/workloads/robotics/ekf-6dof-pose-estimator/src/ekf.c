#include "ekf.h"
#include <math.h>
#include <string.h>
#include <wasm_simd128.h>

static double wrap_pi(double a) {
    while (a > M_PI) a -= 2.0 * M_PI;
    while (a < -M_PI) a += 2.0 * M_PI;
    return a;
}

static void euler_to_rot(double r, double p, double y, double R[3][3]) {
    double cr = cos(r), sr = sin(r);
    double cp = cos(p), sp = sin(p);
    double cy = cos(y), sy = sin(y);

    R[0][0] = cy * cp;
    R[0][1] = cy * sp * sr - sy * cr;
    R[0][2] = cy * sp * cr + sy * sr;

    R[1][0] = sy * cp;
    R[1][1] = sy * sp * sr + cy * cr;
    R[1][2] = sy * sp * cr - cy * sr;

    R[2][0] = -sp;
    R[2][1] = cp * sr;
    R[2][2] = cp * cr;
}

/* Solve 3x3 SPD system S * X = B in-place via Cholesky L * L^T = S */
static int cholesky_solve_3x3(const double S[3][3], const double B[3][EKF_N], double X[3][EKF_N]) {
    double L[3][3];
    memset(L, 0, sizeof(L));

    double d0 = S[0][0];
    if (d0 <= 1e-12) return 0;
    L[0][0] = sqrt(d0);
    L[1][0] = S[1][0] / L[0][0];
    L[2][0] = S[2][0] / L[0][0];

    double d1 = S[1][1] - L[1][0] * L[1][0];
    if (d1 <= 1e-12) return 0;
    L[1][1] = sqrt(d1);
    L[2][1] = (S[2][1] - L[2][0] * L[1][0]) / L[1][1];

    double d2 = S[2][2] - L[2][0] * L[2][0] - L[2][1] * L[2][1];
    if (d2 <= 1e-12) return 0;
    L[2][2] = sqrt(d2);

    for (int col = 0; col < EKF_N; ++col) {
        double y0 = B[0][col] / L[0][0];
        double y1 = (B[1][col] - L[1][0] * y0) / L[1][1];
        double y2 = (B[2][col] - L[2][0] * y0 - L[2][1] * y1) / L[2][2];

        double x2 = y2 / L[2][2];
        double x1 = (y1 - L[2][1] * x2) / L[1][1];
        double x0 = (y0 - L[1][0] * x1 - L[2][0] * x2) / L[0][0];
        X[0][col] = x0;
        X[1][col] = x1;
        X[2][col] = x2;
    }
    return 1;
}

/* Compute M_out = A * B * A^T where all matrices are 15x16-padded using f64x2 SIMD */
static void simd_sandwich_15(const double A[EKF_N][16], const double P[EKF_N][16], double out[EKF_N][16]) {
    double AP[EKF_N][16];
    for (int i = 0; i < EKF_N; ++i) {
        for (int j = 0; j < 16; j += 2) {
            v128_t acc = wasm_f64x2_splat(0.0);
            for (int k = 0; k < EKF_N; ++k) {
                v128_t va = wasm_f64x2_splat(A[i][k]);
                v128_t vp = wasm_v128_load(&P[k][j]);
                acc = wasm_f64x2_add(acc, wasm_f64x2_mul(va, vp));
            }
            wasm_v128_store(&AP[i][j], acc);
        }
    }

    for (int i = 0; i < EKF_N; ++i) {
        for (int j = i; j < EKF_N; ++j) {
            v128_t acc = wasm_f64x2_splat(0.0);
            for (int k = 0; k < 14; k += 2) {
                v128_t v1 = wasm_v128_load(&AP[i][k]);
                v128_t v2 = wasm_v128_load(&A[j][k]);
                acc = wasm_f64x2_add(acc, wasm_f64x2_mul(v1, v2));
            }
            double s = wasm_f64x2_extract_lane(acc, 0) + wasm_f64x2_extract_lane(acc, 1)
                     + AP[i][14] * A[j][14];
            out[i][j] = s;
            out[j][i] = s;
        }
        out[i][15] = 0.0;
    }
}

void ekf_init(EkfState *ekf) {
    memset(ekf, 0, sizeof(*ekf));
    for (int i = 0; i < 3; ++i) ekf->P[i][i] = 0.5;
    for (int i = 3; i < 6; ++i) ekf->P[i][i] = 0.2;
    for (int i = 6; i < 9; ++i) ekf->P[i][i] = 0.05;
    for (int i = 9; i < 12; ++i) ekf->P[i][i] = 1e-3;
    for (int i = 12; i < 15; ++i) ekf->P[i][i] = 1e-2;

    for (int i = 0; i < 3; ++i) ekf->Q[i] = 1e-5;
    for (int i = 3; i < 6; ++i) ekf->Q[i] = 4e-3;
    for (int i = 6; i < 9; ++i) ekf->Q[i] = 8e-4;
    for (int i = 9; i < 12; ++i) ekf->Q[i] = 2e-6;
    for (int i = 12; i < 15; ++i) ekf->Q[i] = 2e-5;
}

void ekf_predict(EkfState *ekf, const SensorFrame *sf, double dt) {
    double roll = ekf->x[6];
    double pitch = ekf->x[7];
    double yaw = ekf->x[8];

    double R[3][3];
    euler_to_rot(roll, pitch, yaw, R);

    double ax = sf->ax - ekf->x[12];
    double ay = sf->ay - ekf->x[13];
    double az = sf->az - ekf->x[14];
    double gx = sf->gx - ekf->x[9];
    double gy = sf->gy - ekf->x[10];
    double gz = sf->gz - ekf->x[11];

    /* World acceleration (removing gravity +9.80665 on +Z) */
    double awx = R[0][0] * ax + R[0][1] * ay + R[0][2] * az;
    double awy = R[1][0] * ax + R[1][1] * ay + R[1][2] * az;
    double awz = R[2][0] * ax + R[2][1] * ay + R[2][2] * az - 9.80665;

    /* State propagation */
    double half_dt2 = 0.5 * dt * dt;
    ekf->x[0] += ekf->x[3] * dt + awx * half_dt2;
    ekf->x[1] += ekf->x[4] * dt + awy * half_dt2;
    ekf->x[2] += ekf->x[5] * dt + awz * half_dt2;

    ekf->x[3] += awx * dt;
    ekf->x[4] += awy * dt;
    ekf->x[5] += awz * dt;

    double sr = sin(roll), cr = cos(roll);
    double cp = cos(pitch);
    if (fabs(cp) < 0.05) cp = (cp >= 0.0) ? 0.05 : -0.05;
    double tp = sin(pitch) / cp;
    double secp = 1.0 / cp;

    double dr = gx + (gy * sr + gz * cr) * tp;
    double dp = gy * cr - gz * sr;
    double dy = (gy * sr + gz * cr) * secp;

    ekf->x[6] = wrap_pi(roll + dr * dt);
    ekf->x[7] = wrap_pi(pitch + dp * dt);
    ekf->x[8] = wrap_pi(yaw + dy * dt);

    /* Linearized 15x15 state transition F */
    double F[EKF_N][16];
    memset(F, 0, sizeof(F));
    for (int i = 0; i < EKF_N; ++i) F[i][i] = 1.0;

    for (int i = 0; i < 3; ++i) F[i][3 + i] = dt;

    /* Velocity sensitivity to attitude (skew-symmetric approximation -R * [a]_x * dt) */
    double skew_a[3][3] = {
        {  0.0, -az,  ay },
        {  az,  0.0, -ax },
        { -ay,  ax,  0.0 }
    };
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            double s = 0.0;
            for (int k = 0; k < 3; ++k) s -= R[i][k] * skew_a[k][j];
            F[3 + i][6 + j] = s * dt;
            F[3 + i][12 + j] = -R[i][j] * dt;
            F[i][12 + j] = -R[i][j] * half_dt2;
        }
    }

    /* Attitude sensitivity to gyro bias */
    F[6][9] = -dt;
    F[6][10] = -sr * tp * dt;
    F[6][11] = -cr * tp * dt;
    F[7][10] = -cr * dt;
    F[7][11] = sr * dt;
    F[8][10] = -sr * secp * dt;
    F[8][11] = -cr * secp * dt;

    double P_next[EKF_N][16];
    simd_sandwich_15(F, ekf->P, P_next);
    for (int i = 0; i < EKF_N; ++i) {
        P_next[i][i] += ekf->Q[i] * dt;
    }
    memcpy(ekf->P, P_next, sizeof(P_next));
}

/* Generic 3-measurement Joseph-form EKF update:
 *   P <- (I - K H) P (I - K H)^T + K R K^T
 */
static double ekf_joseph_update_3(
    EkfState *ekf,
    const double innov[3],
    const double H[3][16],
    const double R_diag[3]
) {
    /* HP = H * P (3x15) */
    double HP[3][EKF_N];
    for (int r = 0; r < 3; ++r) {
        for (int c = 0; c < EKF_N; ++c) {
            double s = 0.0;
            for (int k = 0; k < EKF_N; ++k) s += H[r][k] * ekf->P[k][c];
            HP[r][c] = s;
        }
    }

    /* S = H * P * H^T + R (3x3) */
    double S[3][3];
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            double s = (i == j) ? R_diag[i] : 0.0;
            for (int k = 0; k < EKF_N; ++k) s += HP[i][k] * H[j][k];
            S[i][j] = s;
        }
    }

    /* Solve S * K^T = H * P -> K^T is 3x15 */
    double Kt[3][EKF_N];
    if (!cholesky_solve_3x3(S, HP, Kt)) {
        return 0.0;
    }

    /* State update: x += K * innov */
    double nis = 0.0;
    for (int i = 0; i < EKF_N; ++i) {
        double dx = Kt[0][i] * innov[0] + Kt[1][i] * innov[1] + Kt[2][i] * innov[2];
        ekf->x[i] += dx;
    }
    ekf->x[6] = wrap_pi(ekf->x[6]);
    ekf->x[7] = wrap_pi(ekf->x[7]);
    ekf->x[8] = wrap_pi(ekf->x[8]);

    for (int i = 0; i < 3; ++i) {
        nis += innov[i] * innov[i] / S[i][i];
    }

    /* Joseph form: I_KH = I - K * H (15x16) */
    double I_KH[EKF_N][16];
    memset(I_KH, 0, sizeof(I_KH));
    for (int i = 0; i < EKF_N; ++i) {
        for (int j = 0; j < EKF_N; ++j) {
            double kh = Kt[0][i] * H[0][j] + Kt[1][i] * H[1][j] + Kt[2][i] * H[2][j];
            I_KH[i][j] = ((i == j) ? 1.0 : 0.0) - kh;
        }
    }

    double P_joseph[EKF_N][16];
    simd_sandwich_15(I_KH, ekf->P, P_joseph);

    /* Add K * R * K^T */
    for (int i = 0; i < EKF_N; ++i) {
        for (int j = i; j < EKF_N; ++j) {
            double krk = Kt[0][i] * R_diag[0] * Kt[0][j]
                       + Kt[1][i] * R_diag[1] * Kt[1][j]
                       + Kt[2][i] * R_diag[2] * Kt[2][j];
            double val = P_joseph[i][j] + krk;
            ekf->P[i][j] = val;
            ekf->P[j][i] = val;
        }
    }

    return nis;
}

double ekf_update_odom(EkfState *ekf, double vx_meas, double vy_meas, double vz_meas, double r_var) {
    double R[3][3];
    euler_to_rot(ekf->x[6], ekf->x[7], ekf->x[8], R);

    /* Predicted body-frame velocity v_body = R^T * v_world */
    double pred_v[3];
    for (int i = 0; i < 3; ++i) {
        pred_v[i] = R[0][i] * ekf->x[3] + R[1][i] * ekf->x[4] + R[2][i] * ekf->x[5];
    }

    double innov[3] = {
        vx_meas - pred_v[0],
        vy_meas - pred_v[1],
        vz_meas - pred_v[2]
    };

    double H[3][16];
    memset(H, 0, sizeof(H));
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            H[i][3 + j] = R[j][i];
        }
    }
    double R_diag[3] = { r_var, r_var * 1.5, r_var * 2.0 };
    return ekf_joseph_update_3(ekf, innov, H, R_diag);
}

double ekf_update_gps_baro(EkfState *ekf, double gx, double gy, double bz, double r_xy_var, double r_z_var) {
    double innov[3] = {
        gx - ekf->x[0],
        gy - ekf->x[1],
        bz - ekf->x[2]
    };
    double H[3][16];
    memset(H, 0, sizeof(H));
    H[0][0] = 1.0;
    H[1][1] = 1.0;
    H[2][2] = 1.0;
    double R_diag[3] = { r_xy_var, r_xy_var, r_z_var };
    return ekf_joseph_update_3(ekf, innov, H, R_diag);
}
