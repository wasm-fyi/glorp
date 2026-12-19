#ifndef DOGFIGHT_KINEMATICS_HPP
#define DOGFIGHT_KINEMATICS_HPP

#include <stdint.h>

struct Vec3 {
    float x, y, z;
};

struct Quat {
    float w, x, y, z;
};

struct PidChannel {
    float kp, ki, kd;
    float integral;
    float prev_err;
    float deriv_filt;
    float max_int;
};

enum class TacticalMode : int32_t {
    InterceptLead = 0,
    GunTrack = 1,
    BarrelRollEvade = 2,
    HighYoYoRecover = 3,
    SplitSBreak = 4
};

struct FighterState {
    Vec3 pos;
    Vec3 vel;
    Quat orient;
    Vec3 omega;         /* body rates: roll p, pitch q, yaw r (rad/s) */
    Vec3 accel_world;   /* last world acceleration (m/s^2) */
    float speed;
    float throttle;     /* 0.0 .. 1.0 */
    float specific_energy; /* h + v^2 / (2g) */
    float ps;           /* specific excess power (m/s) */
    float g_load;
    float aoa_rad;
    int32_t team;
    TacticalMode mode;
    float mode_timer;
    float wez_time;
    float min_range_seen;
    PidChannel pid_roll;
    PidChannel pid_pitch;
    PidChannel pid_yaw;
};

Vec3 v3_add(Vec3 a, Vec3 b);
Vec3 v3_sub(Vec3 a, Vec3 b);
Vec3 v3_scale(Vec3 a, float s);
float v3_dot(Vec3 a, Vec3 b);
Vec3 v3_cross(Vec3 a, Vec3 b);
float v3_len(Vec3 a);
Vec3 v3_norm(Vec3 a);

Quat quat_normalize(Quat q);
Quat quat_mul(Quat a, Quat b);
Vec3 quat_rotate(Quat q, Vec3 v);
Vec3 quat_inv_rotate(Quat q, Vec3 v);

void integrate_fighter_step(FighterState &f, float roll_cmd, float pitch_cmd, float yaw_cmd, float throttle_cmd, float dt);
void batch_update_aerodynamics_simd(FighterState *fighters, int32_t count);

#endif
