#pragma once

#include "mahony.hpp"
#include <math.h>

namespace ahrs {

inline Vec3f rotate_earth_to_body(const Quatf& q, Vec3f v) {
    float r00 = 1.0f - 2.0f * (q.y * q.y + q.z * q.z);
    float r10 = 2.0f * (q.x * q.y + q.w * q.z);
    float r20 = 2.0f * (q.x * q.z - q.w * q.y);

    float r01 = 2.0f * (q.x * q.y - q.w * q.z);
    float r11 = 1.0f - 2.0f * (q.x * q.x + q.z * q.z);
    float r21 = 2.0f * (q.y * q.z + q.w * q.x);

    float r02 = 2.0f * (q.x * q.z + q.w * q.y);
    float r12 = 2.0f * (q.y * q.z - q.w * q.x);
    float r22 = 1.0f - 2.0f * (q.x * q.x + q.y * q.y);

    return Vec3f{
        r00 * v.x + r10 * v.y + r20 * v.z,
        r01 * v.x + r11 * v.y + r21 * v.z,
        r02 * v.x + r12 * v.y + r22 * v.z
    };
}

inline void integrate_true_quat(Quatf& q, Vec3f w, float dt) {
    float k1w = 0.5f * (-q.x * w.x - q.y * w.y - q.z * w.z);
    float k1x = 0.5f * ( q.w * w.x + q.y * w.z - q.z * w.y);
    float k1y = 0.5f * ( q.w * w.y - q.x * w.z + q.z * w.x);
    float k1z = 0.5f * ( q.w * w.z + q.x * w.y - q.y * w.x);

    float mw = q.w + 0.5f * dt * k1w;
    float mx = q.x + 0.5f * dt * k1x;
    float my = q.y + 0.5f * dt * k1y;
    float mz = q.z + 0.5f * dt * k1z;

    q.w += dt * 0.5f * (-mx * w.x - my * w.y - mz * w.z);
    q.x += dt * 0.5f * ( mw * w.x + my * w.z - mz * w.y);
    q.y += dt * 0.5f * ( mw * w.y - mx * w.z + mz * w.x);
    q.z += dt * 0.5f * ( mw * w.z + mx * w.y - my * w.x);

    float inv = 1.0f / sqrtf(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z);
    q.w *= inv; q.x *= inv; q.y *= inv; q.z *= inv;
}

struct DroneImuSample {
    Vec3f gyro;
    Vec3f accel;
    Vec3f mag;
};

inline DroneImuSample sim_flight_step(Quatf& q_true, float t, float dt, int scenario) {
    Vec3f w_true{ 0.0f, 0.0f, 0.0f };
    Vec3f bias{ 0.032f, -0.025f, 0.019f };
    Vec3f linear_acc_earth{ 0.0f, 0.0f, 0.0f };

    if (scenario == 0) {
        // Scenario 0: Quadrotor hover & attitude step maneuvers with thermal gyro bias ramp
        w_true.x = 0.65f * sinf(1.8f * t) * cosf(0.4f * t);
        w_true.y = 0.55f * cosf(1.3f * t);
        w_true.z = 0.35f * sinf(0.6f * t);
        bias.x += 0.004f * t;
        bias.y -= 0.003f * t;
    } else {
        // Scenario 1: Coordinated banked turn with high-g centrifugal lateral acceleration
        w_true.x = 1.35f * sinf(2.1f * t);
        w_true.y = 0.95f * sinf(1.5f * t + 0.5f);
        w_true.z = 1.15f;
        if (t > 0.8f && t < 1.8f) {
            // Centrifugal/gust acceleration spikes to test adaptive accel gating
            linear_acc_earth = Vec3f{ 0.45f * sinf(3.0f * t), 0.52f * cosf(2.5f * t), 0.25f };
        }
    }

    integrate_true_quat(q_true, w_true, dt);

    Vec3f specific_force_earth{
        linear_acc_earth.x,
        linear_acc_earth.y,
        1.0f + linear_acc_earth.z
    };
    Vec3f accel = rotate_earth_to_body(q_true, specific_force_earth);
    Vec3f mag = rotate_earth_to_body(q_true, Vec3f{ 0.58f, 0.0f, 0.81f });

    // Motor harmonic vibration on IMU
    float vib = 0.012f * sinf(180.0f * t);
    Vec3f gyro{
        w_true.x + bias.x + 0.003f * sinf(110.0f * t),
        w_true.y + bias.y + 0.003f * cosf(125.0f * t),
        w_true.z + bias.z
    };
    accel.x += vib;
    accel.y -= 0.7f * vib;

    return DroneImuSample{ gyro, accel, mag };
}

} // namespace ahrs
