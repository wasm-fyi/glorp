#ifndef LINKAGE_HPP
#define LINKAGE_HPP

#include <stddef.h>
#include <stdint.h>

namespace glorp_phys {

struct Vec2 {
    double x;
    double y;
};

struct Wrench2D {
    double fx;
    double fy;
    double mz;
};

struct LinkParams {
    double length;      // link length L_i [m]
    double com;         // center-of-mass distance from joint i [m]
    double mass;        // link mass m_i [kg]
    double inertia;     // rotational inertia about CoM I_ci [kg*m^2]
    double damping;     // viscous joint damping b_i [N*m*s/rad]
    double rotor_j;     // reflected motor rotor inertia [kg*m^2]
    double torque_max;  // actuator saturation limit [N*m]
};

struct LinkageState {
    int n_links;
    LinkParams *links;
    // Joint kinematics buffers
    double *q;
    double *qd;
    double *qdd;
    // Link world kinematics buffers
    double *theta;
    double *omega;
    double *alpha;
    Vec2 *joint_pos;
    Vec2 *com_pos;
    Vec2 *com_vel;
    Vec2 *com_acc;
    // External contact wrenches per link (world frame, applied at link tip)
    Wrench2D *ext_wrench;
    // RNEA joint reaction forces (in world frame) & motor torques
    Vec2 *joint_force;
    double *tau_rnea;
    // Tridiagonal joint torque matrix (sub-diag a, diag b, super-diag c) and solved motor torques
    double *tri_a;
    double *tri_b;
    double *tri_c;
    double *tau_motor;
};

LinkageState *create_linkage(int n_links);
void reset_kinematics(LinkageState *st);

// Forward kinematics & inverse dynamics (RNEA)
void forward_kinematics(LinkageState *st, Vec2 base_pos, Vec2 base_acc);
void inverse_dynamics_rnea(LinkageState *st, double gravity_y);

// Coupled tridiagonal joint torque distribution & Thomas solver
void solve_tridiagonal_motor_coupling(LinkageState *st, double coupling_k);

// Compute kinetic + potential energy and instantaneous power for verification
void compute_energy(const LinkageState *st, double gravity_y, double *ke_out, double *pe_out);
double compute_tridiagonal_residual(const LinkageState *st);

} // namespace glorp_phys

#endif
