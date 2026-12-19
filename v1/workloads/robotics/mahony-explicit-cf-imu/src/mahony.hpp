#pragma once

#include <stdint.h>

namespace ahrs {

struct Vec3f {
    float x, y, z;
};

struct Quatf {
    float w, x, y, z;
};

struct MahonyFilter {
    Quatf q;
    Vec3f integral_fb; // integral of weighted error (tracks -gyro_bias)
    float two_kp;
    float two_ki;
    float accel_gate_tol; // adaptive centrifugal acceleration rejection threshold (g)
};

void mahony_init(MahonyFilter& f, float kp, float ki, float accel_gate_tol = 0.35f);
void mahony_set_quat(MahonyFilter& f, float w, float x, float y, float z);

// 6-DOF IMU update (gyro + accel with optional adaptive high-g gating)
void mahony_update_6dof(
    MahonyFilter& f,
    Vec3f gyro,
    Vec3f accel,
    float dt
);

// 9-DOF MARG update (gyro + accel + mag)
void mahony_update_9dof(
    MahonyFilter& f,
    Vec3f gyro,
    Vec3f accel,
    Vec3f mag,
    float dt
);

// Estimated gyro bias vector in rad/s (= -integral_fb)
inline Vec3f mahony_estimated_bias(const MahonyFilter& f) {
    return Vec3f{ -f.integral_fb.x, -f.integral_fb.y, -f.integral_fb.z };
}

float quat_geodesic_error(const Quatf& a, const Quatf& b);

} // namespace ahrs
