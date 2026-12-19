#include "chomp.h"
#include <math.h>

typedef struct {
    double p[3];
    double R[3][3];
} Transform;

static void mat3_mul(const double A[3][3], const double B[3][3], double C[3][3]) {
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) {
            C[i][j] = A[i][0] * B[0][j] + A[i][1] * B[1][j] + A[i][2] * B[2][j];
        }
    }
}

static void rot_z(double theta, double R[3][3]) {
    double c = cos(theta), s = sin(theta);
    R[0][0] =  c; R[0][1] = -s; R[0][2] = 0.0;
    R[1][0] =  s; R[1][1] =  c; R[1][2] = 0.0;
    R[2][0] = 0.0; R[2][1] = 0.0; R[2][2] = 1.0;
}

static void rot_y(double theta, double R[3][3]) {
    double c = cos(theta), s = sin(theta);
    R[0][0] =  c; R[0][1] = 0.0; R[0][2] = s;
    R[1][0] = 0.0; R[1][1] = 1.0; R[1][2] = 0.0;
    R[2][0] = -s; R[2][1] = 0.0; R[2][2] = c;
}

static void rot_x(double theta, double R[3][3]) {
    double c = cos(theta), s = sin(theta);
    R[0][0] = 1.0; R[0][1] = 0.0; R[0][2] = 0.0;
    R[1][0] = 0.0; R[1][1] =  c; R[1][2] = -s;
    R[2][0] = 0.0; R[2][1] =  s; R[2][2] =  c;
}

static void apply_step(
    const Transform *cur,
    int axis_type, /* 0=Z, 1=Y, 2=X */
    double q,
    const double offset[3],
    Transform *next,
    double joint_axis_world[3]
) {
    /* Joint axis in current frame before rotation */
    double local_axis[3] = {
        axis_type == 2 ? 1.0 : 0.0,
        axis_type == 1 ? 1.0 : 0.0,
        axis_type == 0 ? 1.0 : 0.0
    };
    for (int i = 0; i < 3; i++) {
        joint_axis_world[i] =
            cur->R[i][0] * local_axis[0] +
            cur->R[i][1] * local_axis[1] +
            cur->R[i][2] * local_axis[2];
    }

    double Rloc[3][3];
    if (axis_type == 0) rot_z(q, Rloc);
    else if (axis_type == 1) rot_y(q, Rloc);
    else rot_x(q, Rloc);

    mat3_mul(cur->R, Rloc, next->R);
    for (int i = 0; i < 3; i++) {
        next->p[i] = cur->p[i] +
            next->R[i][0] * offset[0] +
            next->R[i][1] * offset[1] +
            next->R[i][2] * offset[2];
    }
}

void arm_fk_and_jacobians(
    const double q[CHOMP_DOF],
    BodySphere spheres[CHOMP_SPHERES],
    double jac[CHOMP_SPHERES][3][CHOMP_DOF]
) {
    /* 6-DOF manipulator link lengths & axes: Z, Y, Y, Y, X, Y */
    const int axes[CHOMP_DOF] = {0, 1, 1, 1, 2, 1};
    const double offsets[CHOMP_DOF][3] = {
        {0.0, 0.0, 0.24},   /* base pedestal -> shoulder */
        {0.0, 0.0, 0.42},   /* upper arm */
        {0.36, 0.0, 0.0},   /* forearm */
        {0.18, 0.0, 0.0},   /* wrist 1 */
        {0.12, 0.0, 0.0},   /* wrist roll */
        {0.10, 0.0, 0.0}    /* end effector */
    };

    Transform frames[CHOMP_DOF + 1];
    frames[0].p[0] = 0.0; frames[0].p[1] = 0.0; frames[0].p[2] = 0.10;
    for (int i = 0; i < 3; i++) {
        for (int j = 0; j < 3; j++) frames[0].R[i][j] = (i == j) ? 1.0 : 0.0;
    }

    double j_origin[CHOMP_DOF][3];
    double j_axis[CHOMP_DOF][3];

    for (int k = 0; k < CHOMP_DOF; k++) {
        j_origin[k][0] = frames[k].p[0];
        j_origin[k][1] = frames[k].p[1];
        j_origin[k][2] = frames[k].p[2];
        apply_step(&frames[k], axes[k], q[k], offsets[k], &frames[k + 1], j_axis[k]);
    }

    /* 9 collision spheres distributed along upper arm, forearm, wrist, and gripper */
    static const struct { int frame_idx; double frac; float rad; } sp_def[CHOMP_SPHERES] = {
        {1, 0.50, 0.075f},
        {1, 1.00, 0.075f},
        {2, 0.33, 0.065f},
        {2, 0.67, 0.065f},
        {2, 1.00, 0.065f},
        {3, 0.50, 0.055f},
        {3, 1.00, 0.055f},
        {4, 1.00, 0.050f},
        {5, 1.00, 0.055f}
    };

    for (int s = 0; s < CHOMP_SPHERES; s++) {
        int f = sp_def[s].frame_idx;
        double t = sp_def[s].frac;
        double sx = frames[f].p[0] + t * (frames[f + 1].p[0] - frames[f].p[0]);
        double sy = frames[f].p[1] + t * (frames[f + 1].p[1] - frames[f].p[1]);
        double sz = frames[f].p[2] + t * (frames[f + 1].p[2] - frames[f].p[2]);
        spheres[s].pos[0] = (float)sx;
        spheres[s].pos[1] = (float)sy;
        spheres[s].pos[2] = (float)sz;
        spheres[s].radius = sp_def[s].rad;

        /* Linear velocity Jacobian J[:, j] = axis_j x (p_sphere - origin_j) for j <= f */
        for (int j = 0; j < CHOMP_DOF; j++) {
            if (j > f) {
                jac[s][0][j] = jac[s][1][j] = jac[s][2][j] = 0.0;
            } else {
                double rx = sx - j_origin[j][0];
                double ry = sy - j_origin[j][1];
                double rz = sz - j_origin[j][2];
                jac[s][0][j] = j_axis[j][1] * rz - j_axis[j][2] * ry;
                jac[s][1][j] = j_axis[j][2] * rx - j_axis[j][0] * rz;
                jac[s][2][j] = j_axis[j][0] * ry - j_axis[j][1] * rx;
            }
        }
    }
}
