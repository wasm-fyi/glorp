#ifndef MADGWICK_H
#define MADGWICK_H

#include <stdint.h>

typedef struct {
    float q0;
    float q1;
    float q2;
    float q3;
    float beta;
} MadgwickFilter;

typedef struct {
    float gx, gy, gz; /* rad/s */
    float ax, ay, az; /* g */
    float mx, my, mz; /* normalized uT */
} ImuSample9Dof;

typedef struct {
    float q0, q1, q2, q3;
} Quat4f;

void madgwick_init(MadgwickFilter *f, float beta);
void madgwick_set_quat(MadgwickFilter *f, float q0, float q1, float q2, float q3);
void madgwick_update_imu(MadgwickFilter *f, float gx, float gy, float gz,
                         float ax, float ay, float az, float dt);
void madgwick_update_marg(MadgwickFilter *f, const ImuSample9Dof *s, float dt);

float quat_angle_error_rad(const MadgwickFilter *f, const Quat4f *q_true);
void quat_to_euler(const MadgwickFilter *f, float *roll, float *pitch, float *yaw);

/* Synthetic rigid-body 3D rotational ground truth & 9-DOF sensor generator */
void imu_sim_step(Quat4f *q_true, float t, float dt, int profile, ImuSample9Dof *out);

#endif
