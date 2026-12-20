#ifndef TRANSFORM_H
#define TRANSFORM_H

#include <stdint.h>

typedef struct {
    double x, y, z;
} Vec3;

typedef struct {
    double x, y, z, w;
} Quat;

typedef struct {
    Vec3 pos;
    Quat orient;
} Pose;

typedef struct {
    double m[16];
} Mat4;

typedef struct {
    Vec3 vel;
    Vec3 ang_vel;
    double inv_mass;
    double spring_k;
    double damping;
} BodyDyn;

typedef struct {
    uint32_t count;
    double fixed_dt;
    double max_frame_dt;
    double accumulator;
    double sim_time;
    Pose *prev_poses;
    Pose *curr_poses;
    BodyDyn *dyn;
} SubstepWorld;

Quat quat_normalize(Quat q);
Quat quat_mul(Quat a, Quat b);
Quat quat_integrate_exp(Quat q, Vec3 omega, double dt);
Quat quat_slerp_shortest(Quat a, Quat b, double alpha);
Pose pose_interpolate(Pose prev, Pose curr, double alpha);
void pose_to_mat4(Pose p, Mat4 *out);

void world_init(SubstepWorld *w, uint32_t count, double fixed_dt, double max_frame_dt);
uint32_t world_step_frame(SubstepWorld *w, double frame_dt, double *out_alpha);
void world_interpolate_matrices(const SubstepWorld *w, double alpha, Mat4 *out_mats);

#endif
