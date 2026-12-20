#include "glorp_shim.h"
#include "xxhash.h"
#include "madgwick.h"
#include <math.h>

typedef struct {
    int32_t q0_q24;
    int32_t q1_q24;
    int32_t q2_q24;
    int32_t q3_q24;
    int32_t err_q20;
} AhrsRecord;

static int32_t quant_f32(float v, float scale) {
    if (v > 32.0f) v = 32.0f;
    if (v < -32.0f) v = -32.0f;
    return (int32_t)(v * scale);
}

static bool verify_madgwick_invariants(void) {
    /* 1. Stationary tilted initial state must converge to identity (level + north) */
    MadgwickFilter f;
    madgwick_init(&f, 0.25f);
    madgwick_set_quat(&f, 0.88f, 0.30f, -0.25f, 0.26f);

    ImuSample9Dof s;
    s.gx = 0.0f; s.gy = 0.0f; s.gz = 0.0f;
    s.ax = 0.0f; s.ay = 0.0f; s.az = 1.0f;
    s.mx = 0.615f; s.my = 0.0f; s.mz = 0.788f;

    for (int i = 0; i < 3000; i++) {
        madgwick_update_marg(&f, &s, 0.002f);
        float norm2 = f.q0 * f.q0 + f.q1 * f.q1 + f.q2 * f.q2 + f.q3 * f.q3;
        if (fabsf(norm2 - 1.0f) > 1e-4f) return false;
    }

    Quat4f q_ident = { 1.0f, 0.0f, 0.0f, 0.0f };
    if (quat_angle_error_rad(&f, &q_ident) > 0.04f) return false;

    /* 2. 6-DOF IMU fallback check when magnetometer == 0 */
    madgwick_set_quat(&f, 0.92f, 0.39f, 0.0f, 0.0f);
    for (int i = 0; i < 3000; i++) {
        madgwick_update_imu(&f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 1.0f, 0.002f);
    }
    float roll = 0.0f, pitch = 0.0f, yaw = 0.0f;
    quat_to_euler(&f, &roll, &pitch, &yaw);
    if (fabsf(roll) > 0.05f || fabsf(pitch) > 0.05f) return false;

    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_madgwick_invariants()) {
        return 0xDEAD0001ULL;
    }

    const uint32_t STEPS_500HZ = 1500;
    const uint32_t STEPS_1KHZ  = 2500;
    const uint32_t TOTAL = STEPS_500HZ + STEPS_1KHZ;

    AhrsRecord *records = (AhrsRecord *)glorp_malloc(TOTAL * sizeof(AhrsRecord));
    if (!records) return 0xDEAD0002ULL;

    /* Run 1: 500 Hz 9-DOF MARG smooth drone maneuver (beta = 0.041) */
    MadgwickFilter f;
    madgwick_init(&f, 0.041f);
    Quat4f q_true = { 1.0f, 0.0f, 0.0f, 0.0f };
    float dt = 0.002f;

    for (uint32_t k = 0; k < STEPS_500HZ; k++) {
        ImuSample9Dof s;
        imu_sim_step(&q_true, (float)k * dt, dt, 0, &s);
        madgwick_update_marg(&f, &s, dt);

        float err = quat_angle_error_rad(&f, &q_true);
        records[k].q0_q24 = quant_f32(f.q0, 16777216.0f);
        records[k].q1_q24 = quant_f32(f.q1, 16777216.0f);
        records[k].q2_q24 = quant_f32(f.q2, 16777216.0f);
        records[k].q3_q24 = quant_f32(f.q3, 16777216.0f);
        records[k].err_q20 = quant_f32(err, 1048576.0f);
    }

    /* Run 2: 1000 Hz agile aerobatic sweep with temporary magnetometer dropout (beta = 0.09) */
    madgwick_init(&f, 0.09f);
    q_true = (Quat4f){ 1.0f, 0.0f, 0.0f, 0.0f };
    dt = 0.001f;

    for (uint32_t k = 0; k < STEPS_1KHZ; k++) {
        ImuSample9Dof s;
        imu_sim_step(&q_true, (float)k * dt, dt, 1, &s);
        madgwick_update_marg(&f, &s, dt);

        float err = quat_angle_error_rad(&f, &q_true);
        uint32_t idx = STEPS_500HZ + k;
        records[idx].q0_q24 = quant_f32(f.q0, 16777216.0f);
        records[idx].q1_q24 = quant_f32(f.q1, 16777216.0f);
        records[idx].q2_q24 = quant_f32(f.q2, 16777216.0f);
        records[idx].q3_q24 = quant_f32(f.q3, 16777216.0f);
        records[idx].err_q20 = quant_f32(err, 1048576.0f);
    }

    return XXH64(records, TOTAL * sizeof(AhrsRecord), 0x4D4144475749434BULL);
}
