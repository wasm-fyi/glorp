#ifndef QUADROTOR_HPP
#define QUADROTOR_HPP

#include "so3_math.hpp"
#include "trajectory.hpp"

struct QuadParams {
    double mass = 1.45;
    double g = 9.80665;
    double arm_len = 0.22;
    double c_tau = 0.018;
    double max_thrust_per_motor = 9.5;
    Mat3 J;
    Mat3 J_inv;

    /* Lee SE(3) gains */
    double kx = 16.0;
    double kv = 7.5;
    double kR = 8.8;
    double kW = 1.45;
};

struct QuadState {
    Vec3 x;
    Vec3 v;
    Mat3 R;
    Vec3 W;
};

struct ControlOutput {
    double total_thrust;
    Vec3 moment;
    double motor_thrusts[4];
    double psi_error; /* Configuration error Psi = 0.5 * tr(I - R_d^T R) in [0, 2] */
};

QuadParams default_quad_params();
ControlOutput lee_se3_control(const QuadState &st, const TrajSetpoint &sp, const QuadParams &p);
void quad_step_rk4(QuadState &st, const ControlOutput &cmd, const QuadParams &p, double dt);

#endif
