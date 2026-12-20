#ifndef KINEMATICS_HPP
#define KINEMATICS_HPP

#include <stdint.h>

static constexpr int NUM_JOINTS = 7;

struct Vec3 {
    double x, y, z;
};

struct alignas(16) SE3 {
    double R[3][4]; /* 4-padded for aligned f64x2 SIMD128 ops */
    Vec3 p;
};

/* 6x7 Geometric Jacobian padded to 8 columns for aligned SIMD128 f64x2 ops */
struct alignas(16) Jacobian6x7 {
    double J[6][8];
};

struct ArmModel {
    double link_z[NUM_JOINTS];
    double offset_x[NUM_JOINTS];
    double axis[NUM_JOINTS][3];
    double q_min[NUM_JOINTS];
    double q_max[NUM_JOINTS];
    double q_nominal[NUM_JOINTS];
};

ArmModel default_7dof_arm();
SE3 forward_kinematics(const ArmModel &arm, const double q[NUM_JOINTS]);
void compute_geometric_jacobian(const ArmModel &arm, const double q[NUM_JOINTS], SE3 &ee_pose, Jacobian6x7 &jac);
void se3_pose_error(const SE3 &cur, const SE3 &target, double err6[6]);

#endif
