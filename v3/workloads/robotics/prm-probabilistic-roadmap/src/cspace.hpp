#ifndef PRM_CSPACE_HPP
#define PRM_CSPACE_HPP

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <math.h>
#include <wasm_simd128.h>

namespace prm {

static constexpr int32_t DOF = 6;
static constexpr int32_t NUM_LINKS = 6;
static constexpr int32_t NUM_OBSTACLES = 8;

struct Vec3 {
    float x, y, z;
};

struct Capsule {
    Vec3 a, b;
    float r;
};

struct AABB {
    Vec3 lo, hi;
};

struct Config {
    float q[8]; /* 6 joints + 2 padding for aligned 128-bit SIMD loads */
};

struct RobotCell {
    float link_len[NUM_LINKS];
    float link_rad[NUM_LINKS];
    float q_min[DOF];
    float q_max[DOF];
    float joint_w[8];
    AABB obstacles[NUM_OBSTACLES];
};

void init_industrial_cell(RobotCell &cell);
void compute_link_capsules(const RobotCell &cell, const Config &cfg, Capsule out_caps[NUM_LINKS]);
bool is_config_valid(const RobotCell &cell, const Config &cfg);
bool is_edge_valid(const RobotCell &cell, const Config &a, const Config &b, float step_res);
float config_distance(const RobotCell &cell, const Config &a, const Config &b);
void halton_config(const RobotCell &cell, int32_t index, Config &out);

} // namespace prm

#endif
