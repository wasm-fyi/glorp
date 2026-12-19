#include "kinematics.hpp"
#include "math.h"
#include <wasm_simd128.h>

static inline float clampf(float x, float lo, float hi) {
    return (x < lo) ? lo : ((x > hi) ? hi : x);
}

Vec3 v3_add(Vec3 a, Vec3 b) { return {a.x + b.x, a.y + b.y, a.z + b.z}; }
Vec3 v3_sub(Vec3 a, Vec3 b) { return {a.x - b.x, a.y - b.y, a.z - b.z}; }
Vec3 v3_scale(Vec3 a, float s) { return {a.x * s, a.y * s, a.z * s}; }
float v3_dot(Vec3 a, Vec3 b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
Vec3 v3_cross(Vec3 a, Vec3 b) {
    return {
        a.y * b.z - a.z * b.y,
        a.z * b.x - a.x * b.z,
        a.x * b.y - a.y * b.x
    };
}
float v3_len(Vec3 a) { return sqrtf(v3_dot(a, a) + 1e-12f); }
Vec3 v3_norm(Vec3 a) {
    float l = v3_len(a);
    return {a.x / l, a.y / l, a.z / l};
}

Quat quat_normalize(Quat q) {
    float n = sqrtf(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z + 1e-12f);
    float inv = 1.0f / n;
    return {q.w * inv, q.x * inv, q.y * inv, q.z * inv};
}

Quat quat_mul(Quat a, Quat b) {
    return {
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w
    };
}

Vec3 quat_rotate(Quat q, Vec3 v) {
    Vec3 u = {q.x, q.y, q.z};
    Vec3 t = v3_scale(v3_cross(u, v), 2.0f);
    return v3_add(v, v3_add(v3_scale(t, q.w), v3_cross(u, t)));
}

Vec3 quat_inv_rotate(Quat q, Vec3 v) {
    Quat conj = {q.w, -q.x, -q.y, -q.z};
    return quat_rotate(conj, v);
}

static float pid_step(PidChannel &p, float err, float dt) {
    p.integral = clampf(p.integral + err * dt, -p.max_int, p.max_int);
    float raw_d = (err - p.prev_err) / dt;
    p.deriv_filt = 0.7f * p.deriv_filt + 0.3f * raw_d;
    p.prev_err = err;
    return p.kp * err + p.ki * p.integral + p.kd * p.deriv_filt;
}

void integrate_fighter_step(
    FighterState &f,
    float roll_cmd,
    float pitch_cmd,
    float yaw_cmd,
    float throttle_cmd,
    float dt
) {
    constexpr float G = 9.80665f;
    constexpr float MASS = 11800.0f;       /* kg */
    constexpr float WING_AREA = 27.87f;    /* m^2 */
    constexpr float MAX_THRUST = 128000.0f;/* N (afterburner) */
    constexpr float CD0 = 0.0185f;
    constexpr float K_INDUCED = 0.095f;

    f.throttle = clampf(f.throttle + clampf(throttle_cmd - f.throttle, -1.8f * dt, 1.8f * dt), 0.12f, 1.0f);

    /* Cascaded rate PID torques -> body angular acceleration */
    float roll_acc = pid_step(f.pid_roll, roll_cmd - f.omega.x, dt);
    float pitch_acc = pid_step(f.pid_pitch, pitch_cmd - f.omega.y, dt);
    float yaw_acc = pid_step(f.pid_yaw, yaw_cmd - f.omega.z, dt);

    f.omega.x = clampf(f.omega.x + roll_acc * dt, -4.5f, 4.5f);
    f.omega.y = clampf(f.omega.y + pitch_acc * dt, -2.2f, 2.2f);
    f.omega.z = clampf(f.omega.z + yaw_acc * dt, -1.4f, 1.4f);

    /* Quaternion derivative integration: dq/dt = 0.5 * q * (0, omega) */
    Quat omega_q = {0.0f, f.omega.x, f.omega.y, f.omega.z};
    Quat dq = quat_mul(f.orient, omega_q);
    f.orient = quat_normalize({
        f.orient.w + 0.5f * dq.w * dt,
        f.orient.x + 0.5f * dq.x * dt,
        f.orient.y + 0.5f * dq.y * dt,
        f.orient.z + 0.5f * dq.z * dt
    });

    /* Body velocity & Angle of Attack */
    Vec3 v_body = quat_inv_rotate(f.orient, f.vel);
    float v_mag = v3_len(f.vel);
    float aoa = (v_body.x > 5.0f) ? (float)atan2((double)(-v_body.z), (double)v_body.x) : 0.0f;
    aoa = clampf(aoa, -0.42f, 0.48f);
    f.aoa_rad = aoa;

    /* Exponential atmosphere density rho(z) (z = altitude in meters) */
    float alt = clampf(f.pos.z, 0.0f, 18000.0f);
    float rho = 1.225f * expf(-alt / 8500.0f);
    float q_dyn = 0.5f * rho * v_mag * v_mag;

    /* Lift coefficient with 9G structural limiter + Mach drag divergence */
    float cl = clampf(4.8f * aoa + 0.12f, -0.6f, 1.55f);
    float mach = v_mag / 320.0f;
    float wave_cd = (mach > 0.85f) ? 0.06f * (mach - 0.85f) * (mach - 0.85f) : 0.0f;
    float cd = CD0 + wave_cd + K_INDUCED * cl * cl;

    float lift = q_dyn * WING_AREA * cl;
    float max_lift = 9.0f * MASS * G;
    if (lift > max_lift) lift = max_lift;
    if (lift < -3.0f * MASS * G) lift = -3.0f * MASS * G;

    float drag = q_dyn * WING_AREA * cd;
    float thrust = MAX_THRUST * f.throttle * (0.62f + 0.38f * (rho / 1.225f));

    /* Sideslip damping force in body Y */
    float side_force = -0.35f * q_dyn * WING_AREA * (v_body.y / (v_mag + 1.0f));
    Vec3 force_body = {thrust - drag, side_force, lift};
    Vec3 force_world = quat_rotate(f.orient, force_body);
    force_world.z -= MASS * G;

    Vec3 acc = v3_scale(force_world, 1.0f / MASS);
    f.accel_world = acc;
    f.vel = v3_add(f.vel, v3_scale(acc, dt));
    f.pos = v3_add(f.pos, v3_scale(f.vel, dt));

    /* Hard floor recovery safety */
    if (f.pos.z < 150.0f) {
        f.pos.z = 150.0f;
        if (f.vel.z < 0.0f) f.vel.z = -0.25f * f.vel.z;
    }

    f.speed = v3_len(f.vel);
    f.g_load = lift / (MASS * G);
    f.ps = f.speed * (thrust - drag) / (MASS * G);
    f.specific_energy = f.pos.z + (f.speed * f.speed) / (2.0f * G);
}

void batch_update_aerodynamics_simd(FighterState *fighters, int32_t count) {
    /* Vectorized 4-lane energy-maneuverability smoothing & G-load telemetry via Wasm 3.0 relaxed-simd */
    float speeds[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    float alts[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    float ps_vals[4] = {0.0f, 0.0f, 0.0f, 0.0f};
    int32_t n = (count > 4) ? 4 : count;
    for (int32_t i = 0; i < n; i++) {
        speeds[i] = fighters[i].speed;
        alts[i] = fighters[i].pos.z;
        ps_vals[i] = fighters[i].ps;
    }

    v128_t vs = wasm_v128_load(speeds);
    v128_t va = wasm_v128_load(alts);
    v128_t vps = wasm_v128_load(ps_vals);
    v128_t inv_2g = wasm_f32x4_splat(1.0f / (2.0f * 9.80665f));
    v128_t ke = wasm_f32x4_mul(wasm_f32x4_mul(vs, vs), inv_2g);
    v128_t es = wasm_f32x4_relaxed_madd(vps, wasm_f32x4_splat(0.05f), wasm_f32x4_add(va, ke));

    /* Lane-select clamp for high-energy vs low-energy flag via relaxed_laneselect */
    v128_t low_thresh = wasm_f32x4_splat(4500.0f);
    v128_t mask = wasm_f32x4_lt(es, low_thresh);
    v128_t adj_es = wasm_i32x4_relaxed_laneselect(low_thresh, es, mask);

    float out_es[4];
    wasm_v128_store(out_es, adj_es);
    for (int32_t i = 0; i < n; i++) {
        fighters[i].specific_energy = 0.5f * fighters[i].specific_energy + 0.5f * out_es[i];
    }
}
