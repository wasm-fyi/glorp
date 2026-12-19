#include "nerf.hpp"
#include <math.h>

static constexpr float NERF_PI = 3.14159265358979323846f;

void nerf_encode_pos(const float p[3], float out[NERF_POS_ENC_DIM]) {
    out[0] = p[0];
    out[1] = p[1];
    out[2] = p[2];
    int32_t idx = 3;
    float freq = NERF_PI;
    for (int32_t l = 0; l < NERF_POS_L; l++) {
        for (int32_t c = 0; c < 3; c++) {
            float arg = freq * p[c];
            out[idx++] = sinf(arg);
            out[idx++] = cosf(arg);
        }
        freq *= 2.0f;
    }
    out[63] = 0.0f;
}

void nerf_encode_dir(const float d[3], float out[NERF_DIR_ENC_DIM]) {
    out[0] = d[0];
    out[1] = d[1];
    out[2] = d[2];
    int32_t idx = 3;
    float freq = NERF_PI;
    for (int32_t l = 0; l < NERF_DIR_L; l++) {
        for (int32_t c = 0; c < 3; c++) {
            float arg = freq * d[c];
            out[idx++] = sinf(arg);
            out[idx++] = cosf(arg);
        }
        freq *= 2.0f;
    }
    out[27] = 0.0f;
}
