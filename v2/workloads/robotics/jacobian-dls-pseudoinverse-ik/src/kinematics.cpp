#include "kinematics.hpp"
#include <math.h>
#include <wasm_simd128.h>

static inline Vec3 vec_cross(const Vec3 &a, const Vec3 &b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}

static inline SE3 se3_identity() {
    SE3 T{};
    T.R[0][0] = 1.0; T.R[1][1] = 1.0; T.R[2][2] = 1.0;
    return T;
}

static inline SE3 se3_mul(const SE3 &A, const SE3 &B) {
    SE3 C{};
    for (int i = 0; i < 3; ++i) {
        v128_t c01 = wasm_f64x2_splat(0.0);
        v128_t c23 = wasm_f64x2_splat(0.0);
        for (int k = 0; k < 3; ++k) {
            v128_t a = wasm_f64x2_splat(A.R[i][k]);
            c01 = wasm_f64x2_add(c01, wasm_f64x2_mul(a, wasm_v128_load(&B.R[k][0])));
            c23 = wasm_f64x2_add(c23, wasm_f64x2_mul(a, wasm_v128_load(&B.R[k][2])));
        }
        wasm_v128_store(&C.R[i][0], c01);
        wasm_v128_store(&C.R[i][2], c23);
    }
    C.p.x = A.R[0][0] * B.p.x + A.R[0][1] * B.p.y + A.R[0][2] * B.p.z + A.p.x;
    C.p.y = A.R[1][0] * B.p.x + A.R[1][1] * B.p.y + A.R[1][2] * B.p.z + A.p.y;
    C.p.z = A.R[2][0] * B.p.x + A.R[2][1] * B.p.y + A.R[2][2] * B.p.z + A.p.z;
    return C;
}

static SE3 axis_angle_se3(const double ax[3], double angle, double dz, double dx) {
    SE3 T = se3_identity();
    T.p = {dx, 0.0, dz};
    double c = cos(angle);
    double s = sin(angle);
    double omc = 1.0 - c;
    double x = ax[0], y = ax[1], z = ax[2];
    T.R[0][0] = c + x * x * omc;     T.R[0][1] = x * y * omc - z * s; T.R[0][2] = x * z * omc + y * s;
    T.R[1][0] = y * x * omc + z * s; T.R[1][1] = c + y * y * omc;     T.R[1][2] = y * z * omc - x * s;
    T.R[2][0] = z * x * omc - y * s; T.R[2][1] = z * y * omc + x * s; T.R[2][2] = c + z * z * omc;
    return T;
}

ArmModel default_7dof_arm() {
    ArmModel arm{};
    /* 7-DOF KUKA LBR iiwa / Franka style anthropomorphic redundant arm */
    const double lz[NUM_JOINTS] = {0.34, 0.00, 0.40, 0.00, 0.38, 0.00, 0.14};
    const double ox[NUM_JOINTS] = {0.00, 0.00, 0.00, 0.04, -0.04, 0.00, 0.00};
    const double ax[NUM_JOINTS][3] = {
        {0, 0, 1}, {0, 1, 0}, {0, 0, 1}, {0, -1, 0}, {0, 0, 1}, {0, 1, 0}, {0, 0, 1}
    };
    const double qmin[NUM_JOINTS] = {-2.96, -2.09, -2.96, -2.09, -2.96, -2.09, -3.05};
    const double qmax[NUM_JOINTS] = { 2.96,  2.09,  2.96,  2.09,  2.96,  2.09,  3.05};
    const double qnom[NUM_JOINTS] = { 0.00,  0.45,  0.00, -1.15,  0.00,  0.75,  0.00};

    for (int j = 0; j < NUM_JOINTS; ++j) {
        arm.link_z[j] = lz[j];
        arm.offset_x[j] = ox[j];
        arm.q_min[j] = qmin[j];
        arm.q_max[j] = qmax[j];
        arm.q_nominal[j] = qnom[j];
        for (int k = 0; k < 3; ++k) arm.axis[j][k] = ax[j][k];
    }
    return arm;
}

SE3 forward_kinematics(const ArmModel &arm, const double q[NUM_JOINTS]) {
    SE3 T = se3_identity();
    for (int j = 0; j < NUM_JOINTS; ++j) {
        SE3 Tj = axis_angle_se3(arm.axis[j], q[j], arm.link_z[j], arm.offset_x[j]);
        T = se3_mul(T, Tj);
    }
    return T;
}

void compute_geometric_jacobian(
    const ArmModel &arm,
    const double q[NUM_JOINTS],
    SE3 &ee_pose,
    Jacobian6x7 &jac
) {
    for (int r = 0; r < 6; ++r) {
        for (int c = 0; c < 8; ++c) jac.J[r][c] = 0.0;
    }

    Vec3 origins[NUM_JOINTS]{};
    Vec3 z_axes[NUM_JOINTS]{};

    SE3 T = se3_identity();
    for (int j = 0; j < NUM_JOINTS; ++j) {
        SE3 Tj = axis_angle_se3(arm.axis[j], q[j], arm.link_z[j], arm.offset_x[j]);
        T = se3_mul(T, Tj);
        origins[j] = T.p;
        const double *a = arm.axis[j];
        z_axes[j] = {
            T.R[0][0] * a[0] + T.R[0][1] * a[1] + T.R[0][2] * a[2],
            T.R[1][0] * a[0] + T.R[1][1] * a[1] + T.R[1][2] * a[2],
            T.R[2][0] * a[0] + T.R[2][1] * a[1] + T.R[2][2] * a[2]
        };
    }
    ee_pose = T;

    for (int j = 0; j < NUM_JOINTS; ++j) {
        Vec3 r = {ee_pose.p.x - origins[j].x, ee_pose.p.y - origins[j].y, ee_pose.p.z - origins[j].z};
        Vec3 v = vec_cross(z_axes[j], r);
        jac.J[0][j] = v.x;
        jac.J[1][j] = v.y;
        jac.J[2][j] = v.z;
        jac.J[3][j] = z_axes[j].x;
        jac.J[4][j] = z_axes[j].y;
        jac.J[5][j] = z_axes[j].z;
    }
}

void se3_pose_error(const SE3 &cur, const SE3 &target, double err6[6]) {
    err6[0] = target.p.x - cur.p.x;
    err6[1] = target.p.y - cur.p.y;
    err6[2] = target.p.z - cur.p.z;

    /* R_err = R_target * R_cur^T -> SO(3) axis-angle error */
    double Re[3][3]{};
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            Re[i][j] = target.R[i][0] * cur.R[j][0] +
                       target.R[i][1] * cur.R[j][1] +
                       target.R[i][2] * cur.R[j][2];
        }
    }
    double tr = Re[0][0] + Re[1][1] + Re[2][2];
    double cos_th = 0.5 * (tr - 1.0);
    if (cos_th > 1.0) cos_th = 1.0;
    if (cos_th < -1.0) cos_th = -1.0;

    double vx = 0.5 * (Re[2][1] - Re[1][2]);
    double vy = 0.5 * (Re[0][2] - Re[2][0]);
    double vz = 0.5 * (Re[1][0] - Re[0][1]);
    double sin_th = sqrt(vx * vx + vy * vy + vz * vz);
    if (sin_th < 1e-10) {
        err6[3] = vx;
        err6[4] = vy;
        err6[5] = vz;
        return;
    }
    double th = atan2(sin_th, cos_th);
    double s = th / sin_th;
    err6[3] = vx * s;
    err6[4] = vy * s;
    err6[5] = vz * s;
}
