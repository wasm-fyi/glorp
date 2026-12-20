#pragma once

#include "math3d.hpp"
#include "bogie.hpp"
#include "terrain.hpp"

namespace sim {

static constexpr int NUM_TRACK_LINKS = 56;

struct TrackLink {
    Vec3 pos;
    Vec3 prev_pos;
    Vec3 vel;
    float mass;
    bool on_ground;
};

struct TrackChainResult {
    Vec3 chassis_force;
    Vec3 chassis_torque;
    float bogie_torques[NUM_ROADWHEELS];
    float idler_pull_x;
    float max_link_strain;
};

class TrackChain {
public:
    TrackLink links[NUM_TRACK_LINKS];
    float link_pitch;
    float track_width;
    float total_tension;

    void init_loop(const TrackSuspensionSide& susp, Vec3 chassis_pos, const Mat3& chassis_rot);
    TrackChainResult step(
        TrackSuspensionSide& susp,
        const ProvingGroundTerrain& terrain,
        Vec3 chassis_pos,
        const Mat3& chassis_rot,
        Vec3 chassis_vel,
        Vec3 chassis_omega,
        float dt,
        int constraint_iters
    );
};

} // namespace sim
