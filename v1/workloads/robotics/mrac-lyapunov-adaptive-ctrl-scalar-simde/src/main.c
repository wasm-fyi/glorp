#include "glorp_shim.h"
#include "mrac.h"
#include "xxhash.h"
#include <math.h>
#include <stdint.h>
#include <string.h>

static inline int32_t quant_i32(float v, float scale) {
    float x = v * scale;
    if (x > 2147483520.0f) return INT32_MAX;
    if (x < -2147483648.0f) return INT32_MIN;
    return (int32_t)(x >= 0.0f ? x + 0.5f : x - 0.5f);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    MracState *state = (MracState *)glorp_malloc(sizeof(MracState));
    MracState *snap = (MracState *)glorp_malloc(sizeof(MracState));
    mrac_init(state);

    const float dt = 0.002f;
    const int steps = 4000; /* 8.0 seconds at 500 Hz */
    int32_t telemetry[256];
    int tel_idx = 0;

    float max_err_after_adapt = 0.0f;
    for (int k = 0; k < steps; k++) {
        float t = (float)k * dt;
        float r1 = 0.65f * sinf(1.4f * t) + 0.25f * cosf(0.7f * t);
        float r2 = 0.50f * cosf(1.1f * t) - 0.20f * sinf(2.1f * t);

        /* Robot picks up a heavy 4.5 kg payload at t = 1.5s and releases at t = 5.5s */
        float payload_kg = 0.0f;
        if (t >= 1.5f && t < 5.5f) {
            payload_kg = 4.5f;
        }

        MracStepMetrics m = mrac_step(state, r1, r2, payload_kg, dt);
        if (t > 3.0f && t < 5.4f && m.err_norm > max_err_after_adapt) {
            max_err_after_adapt = m.err_norm;
        }

        if ((k % 125) == 124 && tel_idx + 4 <= 256) {
            /* Bulk-memory snapshot copy */
            memcpy(snap, state, sizeof(MracState));
            telemetry[tel_idx++] = quant_i32(snap->x[0], 10000.0f);
            telemetry[tel_idx++] = quant_i32(snap->x[2], 10000.0f);
            telemetry[tel_idx++] = quant_i32(m.err_norm, 10000.0f);
            telemetry[tel_idx++] = quant_i32(m.u_norm, 100.0f);
        }
    }

    int32_t final_vec[24];
    for (int i = 0; i < 4; i++) {
        final_vec[i] = quant_i32(state->x[i], 10000.0f);
        final_vec[4 + i] = quant_i32(state->xm[i], 10000.0f);
        final_vec[8 + i] = quant_i32(state->kr[i], 1000.0f);
    }
    for (int i = 0; i < 8; i++) {
        final_vec[12 + i] = quant_i32(state->kx[i], 1000.0f);
    }
    final_vec[20] = quant_i32(state->theta[0], 1000.0f);
    final_vec[21] = quant_i32(state->theta[4], 1000.0f);
    final_vec[22] = quant_i32(max_err_after_adapt, 10000.0f);
    final_vec[23] = tel_idx;

    uint64_t h1 = XXH64(telemetry, (size_t)tel_idx * sizeof(int32_t), 0x9E3779B97F4A7C15ULL);
    uint64_t h2 = XXH64(final_vec, sizeof(final_vec), h1);
    return h2;
}
