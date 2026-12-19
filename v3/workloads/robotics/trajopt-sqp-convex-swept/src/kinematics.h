#ifndef KINEMATICS_H
#define KINEMATICS_H

#include "trajopt_types.h"

void robot_arm_init(RobotArmModel *arm);
void robot_forward_kinematics(const RobotArmModel *arm, const double q[TRAJ_DOF], ArmState *st);
void robot_point_jacobian(const ArmState *st, int32_t link_idx,
                          const double p_world[3], double J[3][TRAJ_DOF]);
void polytope_make_box(ConvexPolytope *poly, float cx, float cy, float cz,
                       float hx, float hy, float hz);
void polytope_make_oct_prism(ConvexPolytope *poly, float x0, float x1,
                             float r0, float r1);
void polytope_compute_aabb(ConvexPolytope *poly);

#endif /* KINEMATICS_H */
