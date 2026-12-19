#pragma once

#include "math3d.hpp"
#include "bogie.hpp"
#include "track_chain.hpp"
#include "terrain.hpp"

namespace sim {

class TrackedVehicle {
public:
    Vec3 pos;
    Vec3 vel;
    Quat rot;
    Vec3 omega;
    float mass;
    Vec3 inv_inertia_local;

    TrackSuspensionSide left_susp;
    TrackSuspensionSide right_susp;
    TrackChain left_chain;
    TrackChain right_chain;

    float max_strain_seen;
    float total_work_joules;

    void init(const ProvingGroundTerrain& terrain);
    void step_frame(const ProvingGroundTerrain& terrain, float frame_dt, int substeps, float target_speed, float steer_cmd);
};

} // namespace sim
