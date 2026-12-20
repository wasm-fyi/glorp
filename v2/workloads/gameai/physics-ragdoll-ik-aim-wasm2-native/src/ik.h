#pragma once
#include "vec3.h"
#include <stdbool.h>
#include <stdint.h>

#define MAX_BONES 10

typedef struct {
    int num_bones;                 // number of segments; num_bones + 1 joints
    Vec3 joints[MAX_BONES + 1];    // world-space joint positions
    float lengths[MAX_BONES];      // fixed bone lengths
    float cone_cos[MAX_BONES];     // minimum dot(dir[i], dir[i-1]) allowed at joint i
    Vec3 root_dir;                 // reference axis for bone 0's cone constraint
    float total_len;
} IKChain;

typedef struct {
    IKChain legs[4];     // FL, FR, RL, RR 4-bone articulated legs
    IKChain spine;       // 5-bone articulated spine/neck/head aim chain
    Vec3 hip_offsets[4]; // body-space attachment points
    Vec3 rest_foot[4];   // body-space neutral foot targets
    Vec3 body_pos;
    float gait_phase;
} CreatureRig;

void ik_chain_init(IKChain* ch, Vec3 root, int num_bones, const float* lengths,
                   const float* cone_deg, Vec3 init_dir);
int solve_fabrik(IKChain* ch, Vec3 target, int max_iters, float tol, bool use_cone);
int solve_ccd(IKChain* ch, Vec3 target, int max_iters, float tol, float max_step_rad);
float ik_max_length_error(const IKChain* ch);

float eval_terrain_height(float x, float z);
void creature_init(CreatureRig* rig);
void creature_step_gait(CreatureRig* rig, float dt, Vec3 forward_vel, Vec3 aim_target,
                        float* out_foot_err_sum, float* out_aim_err);
