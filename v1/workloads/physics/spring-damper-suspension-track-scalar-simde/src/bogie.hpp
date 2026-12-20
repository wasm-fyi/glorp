#pragma once

#include "math3d.hpp"

namespace sim {

static constexpr int NUM_ROADWHEELS = 6;
static constexpr int NUM_RETURN_ROLLERS = 3;

struct RoadwheelBogie {
    Vec3 pivot_local;        // Torsion-bar swing arm pivot in chassis frame
    float arm_length;        // Swing arm length (m)
    float radius;            // Roadwheel radius (m)
    float angle;             // Swing arm angle below horizontal (rad), >0 means drooping down
    float angle_vel;         // Angular velocity of swing arm (rad/s)
    float rest_angle;        // Unloaded equilibrium angle (rad)
    float min_angle;         // Bump stop upper limit (compressed)
    float max_angle;         // Rebound stop lower limit
    float torsion_k;         // Torsion bar stiffness (N*m/rad)
    float damper_comp;       // Compression damping (N*m*s/rad)
    float damper_reb;        // Rebound damping (N*m*s/rad)
    float wheel_omega;       // Wheel spin rate (rad/s)
    Vec3 world_center;       // Cached world center
    Vec3 world_vel;          // Cached world velocity
    float load_force;        // Instantaneous vertical contact load (N)
};

struct IdlerTensioner {
    Vec3 base_local;         // Nominal front idler mount in chassis frame
    float radius;            // Idler radius (m)
    float slide_offset;      // Hydraulic tensioner forward extension (m)
    float slide_vel;         // Tensioner piston velocity (m/s)
    float preload_force;     // Nitrogen accumulator preload (N)
    float spring_k;          // Tensioner stiffness (N/m)
    float damper_c;          // Tensioner damping (N*s/m)
    Vec3 world_center;
};

struct DriveSprocket {
    Vec3 mount_local;        // Rear drive sprocket center in chassis frame
    float pitch_radius;      // Sprocket pitch radius (m)
    float omega;             // Sprocket angular speed (rad/s)
    float drive_torque;      // Applied axle torque (N*m)
    Vec3 world_center;
};

struct TrackSuspensionSide {
    float z_offset; // -half_track_gauge or +half_track_gauge
    RoadwheelBogie bogies[NUM_ROADWHEELS];
    IdlerTensioner idler;
    DriveSprocket sprocket;
    Vec3 roller_local[NUM_RETURN_ROLLERS];
    float roller_radius;
    Vec3 roller_world[NUM_RETURN_ROLLERS];

    void init(float z_side);
    void update_kinematics(Vec3 chassis_pos, const Mat3& chassis_rot, Vec3 chassis_vel, Vec3 chassis_omega);
    void integrate_bogies(float dt, const float* external_torque);
    void integrate_idler(float dt, float chain_pull_x);
};

} // namespace sim
