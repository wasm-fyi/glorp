#ifndef TRAJECTORY_HPP
#define TRAJECTORY_HPP

#include "so3_math.hpp"

struct TrajSetpoint {
    Vec3 pos;
    Vec3 vel;
    Vec3 acc;
    Vec3 jerk;
    Vec3 b1d;
    Vec3 omega_flip;
    Mat3 R_flip;
    bool use_flip_attitude;
};

inline TrajSetpoint sample_aerobatic_trajectory(double t) {
    TrajSetpoint sp{};

    /* Phase 2 [1.0s, 1.8s]: Full 360-degree inverted flip around body X axis while translating */
    if (t >= 1.0 && t <= 1.8) {
        double tau = (t - 1.0) / 0.8; // [0, 1]
        /* Minimum-snap C^2 quintic angle profile: s(tau) = 10 tau^3 - 15 tau^4 + 6 tau^5 */
        double t2 = tau * tau;
        double t3 = t2 * tau;
        double s = 10.0 * t3 - 15.0 * t3 * tau + 6.0 * t3 * t2;
        double ds = (30.0 * t2 - 60.0 * t3 + 30.0 * t2 * t2) / 0.8;
        double roll = 2.0 * M_PI * s;
        double wx = 2.0 * M_PI * ds;

        sp.pos = {2.5 * t, 0.4 * sin(2.0 * M_PI * t), -2.2 - 0.8 * sin(M_PI * tau)};
        sp.vel = {2.5, 0.4 * 2.0 * M_PI * cos(2.0 * M_PI * t), -0.8 * (M_PI / 0.8) * cos(M_PI * tau)};
        sp.acc = {0.0, -0.4 * 4.0 * M_PI * M_PI * sin(2.0 * M_PI * t), 0.8 * (M_PI / 0.8) * (M_PI / 0.8) * sin(M_PI * tau)};
        sp.jerk = {0.0, 0.0, 0.0};
        sp.b1d = {1.0, 0.0, 0.0};
        sp.R_flip = rodrigues_exp({roll, 0.0, 0.0});
        sp.omega_flip = {wx, 0.0, 0.0};
        sp.use_flip_attitude = true;
        return sp;
    }

    /* High-speed figure-8 / helix trajectory before and after the inverted flip */
    double w = 2.2;
    double r = 2.6;
    double x = r * sin(w * t) + 1.1 * t;
    double y = 1.6 * sin(2.0 * w * t);
    double z = -2.2 + 0.5 * cos(w * t);

    double vx = r * w * cos(w * t) + 1.1;
    double vy = 3.2 * w * cos(2.0 * w * t);
    double vz = -0.5 * w * sin(w * t);

    double ax = -r * w * w * sin(w * t);
    double ay = -6.4 * w * w * sin(2.0 * w * t);
    double az = -0.5 * w * w * cos(w * t);

    double jx = -r * w * w * w * cos(w * t);
    double jy = -12.8 * w * w * w * cos(2.0 * w * t);
    double jz = 0.5 * w * w * w * sin(w * t);

    sp.pos = {x, y, z};
    sp.vel = {vx, vy, vz};
    sp.acc = {ax, ay, az};
    sp.jerk = {jx, jy, jz};
    sp.b1d = normalize({cos(0.45 * t), sin(0.45 * t), 0.0});
    sp.use_flip_attitude = false;
    return sp;
}

#endif
