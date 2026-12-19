#include "glorp_shim.h"
#include "xxhash.h"
#include "mahony.hpp"
#include "flight_sim.hpp"
#include <math.h>

namespace {

struct MahonyRecord {
    int32_t qw_q24;
    int32_t qx_q24;
    int32_t qy_q24;
    int32_t qz_q24;
    int32_t bx_q20;
    int32_t by_q20;
    int32_t bz_q20;
};

int32_t quant_f32(float v, float scale) {
    if (v > 16.0f) v = 16.0f;
    if (v < -16.0f) v = -16.0f;
    return static_cast<int32_t>(v * scale);
}

bool verify_mahony_invariants() {
    // 1. Stationary convergence + explicit gyro bias estimation check
    ahrs::MahonyFilter f;
    ahrs::mahony_init(f, 2.5f, 1.2f, 0.40f);
    ahrs::mahony_set_quat(f, 0.91f, 0.25f, -0.22f, 0.24f);

    const ahrs::Vec3f true_bias{ 0.045f, -0.032f, 0.018f };
    const ahrs::Vec3f accel{ 0.0f, 0.0f, 1.0f };
    const ahrs::Vec3f mag{ 0.58f, 0.0f, 0.81f };

    constexpr float DT = 0.002f;
    for (int i = 0; i < 15000; ++i) {
        ahrs::mahony_update_9dof(f, true_bias, accel, mag, DT);
        float n2 = f.q.w * f.q.w + f.q.x * f.q.x + f.q.y * f.q.y + f.q.z * f.q.z;
        if (fabsf(n2 - 1.0f) > 1e-4f) return false;
    }

    ahrs::Quatf q_ident{ 1.0f, 0.0f, 0.0f, 0.0f };
    if (ahrs::quat_geodesic_error(f.q, q_ident) > 0.005f) return false;

    ahrs::Vec3f est_bias = ahrs::mahony_estimated_bias(f);
    if (fabsf(est_bias.x - true_bias.x) > 1e-3f) return false;
    if (fabsf(est_bias.y - true_bias.y) > 1e-3f) return false;
    if (fabsf(est_bias.z - true_bias.z) > 1e-3f) return false;

    return true;
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_mahony_invariants()) {
        return 0xDEAD0001ULL;
    }

    constexpr uint32_t STEPS_EP1 = 2000; // 4s at 500 Hz
    constexpr uint32_t STEPS_EP2 = 2500; // 2.5s at 1 kHz
    constexpr uint32_t TOTAL = STEPS_EP1 + STEPS_EP2;

    auto* log = static_cast<MahonyRecord*>(
        glorp_malloc(TOTAL * sizeof(MahonyRecord))
    );
    if (!log) return 0xDEAD0002ULL;

    // Episode 1: 500 Hz 6-DOF hover & attitude maneuver with gyro bias ramp
    ahrs::MahonyFilter f;
    ahrs::mahony_init(f, 0.85f, 0.12f, 0.35f);
    ahrs::Quatf q_true{ 1.0f, 0.0f, 0.0f, 0.0f };
    float dt = 0.002f;

    for (uint32_t k = 0; k < STEPS_EP1; ++k) {
        auto s = ahrs::sim_flight_step(q_true, static_cast<float>(k) * dt, dt, 0);
        ahrs::mahony_update_6dof(f, s.gyro, s.accel, dt);
        ahrs::Vec3f b = ahrs::mahony_estimated_bias(f);

        log[k] = MahonyRecord{
            quant_f32(f.q.w, 16777216.0f),
            quant_f32(f.q.x, 16777216.0f),
            quant_f32(f.q.y, 16777216.0f),
            quant_f32(f.q.z, 16777216.0f),
            quant_f32(b.x, 1048576.0f),
            quant_f32(b.y, 1048576.0f),
            quant_f32(b.z, 1048576.0f)
        };
    }

    // Episode 2: 1000 Hz 9-DOF coordinated banked turn with high-g accel gating
    ahrs::mahony_init(f, 1.15f, 0.18f, 0.28f);
    q_true = ahrs::Quatf{ 1.0f, 0.0f, 0.0f, 0.0f };
    dt = 0.001f;

    for (uint32_t k = 0; k < STEPS_EP2; ++k) {
        auto s = ahrs::sim_flight_step(q_true, static_cast<float>(k) * dt, dt, 1);
        ahrs::mahony_update_9dof(f, s.gyro, s.accel, s.mag, dt);
        ahrs::Vec3f b = ahrs::mahony_estimated_bias(f);

        log[STEPS_EP1 + k] = MahonyRecord{
            quant_f32(f.q.w, 16777216.0f),
            quant_f32(f.q.x, 16777216.0f),
            quant_f32(f.q.y, 16777216.0f),
            quant_f32(f.q.z, 16777216.0f),
            quant_f32(b.x, 1048576.0f),
            quant_f32(b.y, 1048576.0f),
            quant_f32(b.z, 1048576.0f)
        };
    }

    return XXH64(log, TOTAL * sizeof(MahonyRecord), 0x4D41484F4E595049ULL);
}
