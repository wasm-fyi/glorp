#include "mahony.hpp"
#include <math.h>

namespace ahrs {

namespace {

inline float inv_sqrt_exact(float x) {
    return (x > 0.0f) ? (1.0f / sqrtf(x)) : 0.0f;
}

inline void normalize_quat(Quatf& q) {
    float inv = inv_sqrt_exact(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z);
    if (inv > 0.0f) {
        q.w *= inv;
        q.x *= inv;
        q.y *= inv;
        q.z *= inv;
    } else {
        q = Quatf{ 1.0f, 0.0f, 0.0f, 0.0f };
    }
}

// Compute adaptive accel gain weight in [0.08, 1.0] to attenuate centrifugal acceleration corruption
inline float compute_accel_weight(float accel_norm, float tol) {
    if (tol <= 0.0f) return 1.0f;
    float dev = fabsf(accel_norm - 1.0f);
    if (dev <= 0.05f) return 1.0f;
    if (dev >= tol) return 0.08f;
    float u = (dev - 0.05f) / (tol - 0.05f);
    return 1.0f - 0.92f * u;
}

inline void apply_feedback_and_integrate(MahonyFilter& f, Vec3f gyro, Vec3f err, float dt) {
    // Integral feedback for explicit bias observation (anti-windup clamped at +/- 0.5 rad/s)
    if (f.two_ki > 0.0f) {
        f.integral_fb.x += f.two_ki * err.x * dt;
        f.integral_fb.y += f.two_ki * err.y * dt;
        f.integral_fb.z += f.two_ki * err.z * dt;

        auto clamp_b = [](float b) -> float {
            if (b > 0.5f) return 0.5f;
            if (b < -0.5f) return -0.5f;
            return b;
        };
        f.integral_fb.x = clamp_b(f.integral_fb.x);
        f.integral_fb.y = clamp_b(f.integral_fb.y);
        f.integral_fb.z = clamp_b(f.integral_fb.z);

        gyro.x += f.integral_fb.x;
        gyro.y += f.integral_fb.y;
        gyro.z += f.integral_fb.z;
    }

    // Proportional feedback
    gyro.x += f.two_kp * err.x;
    gyro.y += f.two_kp * err.y;
    gyro.z += f.two_kp * err.z;

    // Quaternion kinematics integration: dq/dt = 0.5 * q * (0, gyro)
    float half_dt = 0.5f * dt;
    float gx = gyro.x * half_dt;
    float gy = gyro.y * half_dt;
    float gz = gyro.z * half_dt;

    float qw = f.q.w, qx = f.q.x, qy = f.q.y, qz = f.q.z;
    f.q.w += (-qx * gx - qy * gy - qz * gz);
    f.q.x += ( qw * gx + qy * gz - qz * gy);
    f.q.y += ( qw * gy - qx * gz + qz * gx);
    f.q.z += ( qw * gz + qx * gy - qy * gx);
    normalize_quat(f.q);
}

} // namespace

void mahony_init(MahonyFilter& f, float kp, float ki, float accel_gate_tol) {
    f.q = Quatf{ 1.0f, 0.0f, 0.0f, 0.0f };
    f.integral_fb = Vec3f{ 0.0f, 0.0f, 0.0f };
    f.two_kp = 2.0f * kp;
    f.two_ki = 2.0f * ki;
    f.accel_gate_tol = accel_gate_tol;
}

void mahony_set_quat(MahonyFilter& f, float w, float x, float y, float z) {
    f.q = Quatf{ w, x, y, z };
    normalize_quat(f.q);
}

void mahony_update_6dof(MahonyFilter& f, Vec3f gyro, Vec3f accel, float dt) {
    Vec3f err{ 0.0f, 0.0f, 0.0f };
    float a2 = accel.x * accel.x + accel.y * accel.y + accel.z * accel.z;

    if (a2 > 1e-10f) {
        float anorm = sqrtf(a2);
        float inv_a = 1.0f / anorm;
        float ax = accel.x * inv_a;
        float ay = accel.y * inv_a;
        float az = accel.z * inv_a;

        // Estimated gravity direction v = R(q)^T * (0, 0, 1) (half-scale saves muls)
        float vx = f.q.x * f.q.z - f.q.w * f.q.y;
        float vy = f.q.w * f.q.x + f.q.y * f.q.z;
        float vz = f.q.w * f.q.w - 0.5f + f.q.z * f.q.z;

        float w_a = compute_accel_weight(anorm, f.accel_gate_tol);
        // Cross product a x v
        err.x = w_a * (ay * vz - az * vy);
        err.y = w_a * (az * vx - ax * vz);
        err.z = w_a * (ax * vy - ay * vx);
    }

    apply_feedback_and_integrate(f, gyro, err, dt);
}

void mahony_update_9dof(MahonyFilter& f, Vec3f gyro, Vec3f accel, Vec3f mag, float dt) {
    float m2 = mag.x * mag.x + mag.y * mag.y + mag.z * mag.z;
    if (m2 <= 1e-10f) {
        mahony_update_6dof(f, gyro, accel, dt);
        return;
    }

    Vec3f err{ 0.0f, 0.0f, 0.0f };
    float a2 = accel.x * accel.x + accel.y * accel.y + accel.z * accel.z;
    if (a2 > 1e-10f) {
        float anorm = sqrtf(a2);
        float inv_a = 1.0f / anorm;
        float ax = accel.x * inv_a;
        float ay = accel.y * inv_a;
        float az = accel.z * inv_a;

        float inv_m = inv_sqrt_exact(m2);
        float mx = mag.x * inv_m;
        float my = mag.y * inv_m;
        float mz = mag.z * inv_m;

        float q0 = f.q.w, q1 = f.q.x, q2 = f.q.y, q3 = f.q.z;
        float q0q0 = q0 * q0;
        float q0q1 = q0 * q1;
        float q0q2 = q0 * q2;
        float q0q3 = q0 * q3;
        float q1q1 = q1 * q1;
        float q1q2 = q1 * q2;
        float q1q3 = q1 * q3;
        float q2q2 = q2 * q2;
        float q2q3 = q2 * q3;
        float q3q3 = q3 * q3;

        // Earth magnetic reference direction h = q * (0, m) * q^*
        float hx = 2.0f * (mx * (0.5f - q2q2 - q3q3) + my * (q1q2 - q0q3) + mz * (q1q3 + q0q2));
        float hy = 2.0f * (mx * (q1q2 + q0q3) + my * (0.5f - q1q1 - q3q3) + mz * (q2q3 - q0q1));
        float bx = sqrtf(hx * hx + hy * hy);
        float bz = 2.0f * (mx * (q1q3 - q0q2) + my * (q2q3 + q0q1) + mz * (0.5f - q1q1 - q2q2));

        // Estimated gravity (half-scale) & magnetic field vectors in body frame
        float halfvx = q1q3 - q0q2;
        float halfvy = q0q1 + q2q3;
        float halfvz = q0q0 - 0.5f + q3q3;

        float halfwx = bx * (0.5f - q2q2 - q3q3) + bz * (q1q3 - q0q2);
        float halfwy = bx * (q1q2 - q0q3) + bz * (q0q1 + q2q3);
        float halfwz = bx * (q0q2 + q1q3) + bz * (0.5f - q1q1 - q2q2);

        float w_a = compute_accel_weight(anorm, f.accel_gate_tol);
        err.x = w_a * (ay * halfvz - az * halfvy) + (my * halfwz - mz * halfwy);
        err.y = w_a * (az * halfvx - ax * halfvz) + (mz * halfwx - mx * halfwz);
        err.z = w_a * (ax * halfvy - ay * halfvx) + (mx * halfwy - my * halfwx);
    }

    apply_feedback_and_integrate(f, gyro, err, dt);
}

float quat_geodesic_error(const Quatf& a, const Quatf& b) {
    float d = a.w * b.w + a.x * b.x + a.y * b.y + a.z * b.z;
    if (d < 0.0f) d = -d;
    if (d > 1.0f) d = 1.0f;
    return 2.0f * static_cast<float>(atan2(static_cast<double>(sqrtf(1.0f - d * d)), static_cast<double>(d)));
}

} // namespace ahrs
