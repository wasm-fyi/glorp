#ifndef DOGFIGHT_GUIDANCE_HPP
#define DOGFIGHT_GUIDANCE_HPP

#include "kinematics.hpp"

struct GuidanceCmd {
    float roll_rate;
    float pitch_rate;
    float yaw_rate;
    float throttle;
};

GuidanceCmd compute_pn_guidance(FighterState &self, const FighterState &target, float dt);

#endif
