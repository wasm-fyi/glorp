#ifndef PRISMATIC_H
#define PRISMATIC_H

#include "math3d.h"

typedef struct {
    Vec3 pos;
    Quat quat;
    Vec3 vel;
    Vec3 ang_vel;
    double inv_mass;
    Vec3 inv_inertia_body;  /* diagonal inverse inertia in body frame */
    Mat3 inv_inertia_world; /* R * diag(inv_inertia_body) * R^T */
    Vec3 force;
    Vec3 torque;
} RigidBody;

typedef struct {
    int body_a;             /* -1 means static world */
    int body_b;
    Vec3 local_anchor_a;
    Vec3 local_anchor_b;
    Vec3 local_axis_a;      /* unit slide axis in A's local frame */
    Vec3 local_t1_a;        /* perpendicular unit vector 1 */
    Vec3 local_t2_a;        /* perpendicular unit vector 2 */
    Quat q_ref;             /* reference relative orientation q_A^* * q_B */

    double min_slide;
    double max_slide;
    double stop_stiffness;  /* Hooke spring k on end-stops [N/m] */
    double stop_damping;    /* end-stop damping c [N*s/m] */

    double motor_target_vel;
    double motor_max_force;

    double last_slide;
    double last_slide_vel;
    double last_err_perp;
    double last_err_rot;
    double lambda_5[5];
    double lambda_motor;
} PrismaticJoint;

typedef struct {
    /* 5 rows x 12 cols (va, wa, vb, wb) + bias C_err */
    Vec3 j_va[5], j_wa[5], j_vb[5], j_wb[5];
    double pos_err[5];
    Vec3 axis_w;
    double slide;
    double slide_vel;
} PrismaticJacobian;

void rb_init_box(RigidBody *b, double mass, double hx, double hy, double hz, Vec3 pos, Quat q);
void rb_init_static(RigidBody *b, Vec3 pos, Quat q);
void rb_update_world_inertia(RigidBody *b);

void prismatic_init(
    PrismaticJoint *j,
    int idx_a, const RigidBody *a,
    int idx_b, const RigidBody *b,
    Vec3 world_anchor, Vec3 world_axis,
    double min_slide, double max_slide,
    double stop_stiffness, double stop_damping
);

void prismatic_build_jacobian(
    const PrismaticJoint *j,
    const RigidBody *bodies,
    PrismaticJacobian *jac
);

void prismatic_step_system(
    RigidBody *bodies, int num_bodies,
    PrismaticJoint *joints, int num_joints,
    double dt, Vec3 gravity, int solver_iters
);

#endif
