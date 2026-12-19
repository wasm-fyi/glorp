#include "madgwick.h"
#include <math.h>

/* Rotate earth-frame vector v into body-frame via q^* v q */
static void rotate_earth_to_body(const Quat4f *q, float vx, float vy, float vz,
                                 float *bx, float *by, float *bz) {
    float q0 = q->q0, q1 = q->q1, q2 = q->q2, q3 = q->q3;
    /* R(q)^T * v */
    float r00 = 1.0f - 2.0f * (q2 * q2 + q3 * q3);
    float r10 = 2.0f * (q1 * q2 + q0 * q3);
    float r20 = 2.0f * (q1 * q3 - q0 * q2);

    float r01 = 2.0f * (q1 * q2 - q0 * q3);
    float r11 = 1.0f - 2.0f * (q1 * q1 + q3 * q3);
    float r21 = 2.0f * (q2 * q3 + q0 * q1);

    float r02 = 2.0f * (q1 * q3 + q0 * q2);
    float r12 = 2.0f * (q2 * q3 - q0 * q1);
    float r22 = 1.0f - 2.0f * (q1 * q1 + q2 * q2);

    *bx = r00 * vx + r10 * vy + r20 * vz;
    *by = r01 * vx + r11 * vy + r21 * vz;
    *bz = r02 * vx + r12 * vy + r22 * vz;
}

static void quat_integrate_rk2(Quat4f *q, float wx, float wy, float wz, float dt) {
    float q0 = q->q0, q1 = q->q1, q2 = q->q2, q3 = q->q3;
    float k1_0 = 0.5f * (-q1 * wx - q2 * wy - q3 * wz);
    float k1_1 = 0.5f * ( q0 * wx + q2 * wz - q3 * wy);
    float k1_2 = 0.5f * ( q0 * wy - q1 * wz + q3 * wx);
    float k1_3 = 0.5f * ( q0 * wz + q1 * wy - q2 * wx);

    float mq0 = q0 + 0.5f * dt * k1_0;
    float mq1 = q1 + 0.5f * dt * k1_1;
    float mq2 = q2 + 0.5f * dt * k1_2;
    float mq3 = q3 + 0.5f * dt * k1_3;

    q0 += dt * 0.5f * (-mq1 * wx - mq2 * wy - mq3 * wz);
    q1 += dt * 0.5f * ( mq0 * wx + mq2 * wz - mq3 * wy);
    q2 += dt * 0.5f * ( mq0 * wy - mq1 * wz + mq3 * wx);
    q3 += dt * 0.5f * ( mq0 * wz + mq1 * wy - mq2 * wx);

    float inv = 1.0f / sqrtf(q0 * q0 + q1 * q1 + q2 * q2 + q3 * q3);
    q->q0 = q0 * inv;
    q->q1 = q1 * inv;
    q->q2 = q2 * inv;
    q->q3 = q3 * inv;
}

void imu_sim_step(Quat4f *q_true, float t, float dt, int profile, ImuSample9Dof *out) {
    float wx, wy, wz;
    if (profile == 0) {
        /* Smooth multi-axis drone figure-8 attitude maneuver */
        wx = 0.85f * sinf(1.4f * t) + 0.25f * cosf(3.1f * t);
        wy = 0.72f * cosf(1.1f * t) - 0.18f * sinf(2.6f * t);
        wz = 0.55f * sinf(0.7f * t + 0.4f);
    } else {
        /* Agile aerobatic roll/pitch/yaw sweep */
        wx = 1.9f * sinf(2.3f * t) + 0.4f * sinf(7.5f * t);
        wy = 1.4f * cosf(1.9f * t);
        wz = 1.2f * sinf(1.3f * t) + 0.3f * cosf(4.2f * t);
    }

    quat_integrate_rk2(q_true, wx, wy, wz, dt);

    /* Earth gravity = (0, 0, +1g) in Madgwick's sensor-frame convention */
    float ax, ay, az;
    rotate_earth_to_body(q_true, 0.0f, 0.0f, 1.0f, &ax, &ay, &az);

    /* Earth geomagnetic field with ~52 deg inclination: north=0.615, down=0.788 */
    float mx, my, mz;
    rotate_earth_to_body(q_true, 0.615f, 0.0f, 0.788f, &mx, &my, &mz);

    /* Add deterministic rotor vibration & gyro drift bias */
    float vib = 0.015f * sinf(140.0f * t);
    out->gx = wx + 0.012f + 0.004f * cosf(85.0f * t);
    out->gy = wy - 0.009f + 0.004f * sinf(92.0f * t);
    out->gz = wz + 0.007f;
    out->ax = ax + vib;
    out->ay = ay - 0.8f * vib;
    out->az = az + 0.5f * vib;

    /* Simulate temporary magnetometer dropout in middle of profile 1 */
    if (profile == 1 && t > 1.2f && t < 1.6f) {
        out->mx = 0.0f;
        out->my = 0.0f;
        out->mz = 0.0f;
    } else {
        out->mx = mx;
        out->my = my;
        out->mz = mz;
    }
}
