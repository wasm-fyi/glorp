#ifndef NERF_HPP
#define NERF_HPP

#include <stdint.h>
#include <stddef.h>

static constexpr int32_t NERF_POS_L = 10;
static constexpr int32_t NERF_DIR_L = 4;
// 3 + 6 * 10 = 63 -> padded to 64 for SIMD alignment
static constexpr int32_t NERF_POS_ENC_DIM = 64;
// 3 + 6 * 4 = 27 -> padded to 28 for SIMD alignment
static constexpr int32_t NERF_DIR_ENC_DIM = 28;
static constexpr int32_t NERF_WIDTH = 64;
static constexpr int32_t NERF_SKIP_IN = NERF_WIDTH + NERF_POS_ENC_DIM; // 128
static constexpr int32_t NERF_COLOR_IN = NERF_WIDTH + NERF_DIR_ENC_DIM; // 92
static constexpr int32_t NERF_COLOR_HID = 32;
static constexpr int32_t NERF_NUM_RAYS = 64;
static constexpr int32_t NERF_SAMPLES_PER_RAY = 16;

struct NerfMlp {
    // 8-layer spatial MLP with skip connection at layer 4
    float w0[NERF_WIDTH * NERF_POS_ENC_DIM];
    float b0[NERF_WIDTH];

    float w1[NERF_WIDTH * NERF_WIDTH];
    float b1[NERF_WIDTH];

    float w2[NERF_WIDTH * NERF_WIDTH];
    float b2[NERF_WIDTH];

    float w3[NERF_WIDTH * NERF_WIDTH];
    float b3[NERF_WIDTH];

    float w4[NERF_WIDTH * NERF_SKIP_IN];
    float b4[NERF_WIDTH];

    float w5[NERF_WIDTH * NERF_WIDTH];
    float b5[NERF_WIDTH];

    float w6[NERF_WIDTH * NERF_WIDTH];
    float b6[NERF_WIDTH];

    float w7[NERF_WIDTH * NERF_WIDTH];
    float b7[NERF_WIDTH];

    // Density + feature bottleneck + view-dependent RGB head
    float w_sigma[NERF_WIDTH];
    float b_sigma;

    float w_feat[NERF_WIDTH * NERF_WIDTH];
    float b_feat[NERF_WIDTH];

    float w_rgb_hid[NERF_COLOR_HID * NERF_COLOR_IN];
    float b_rgb_hid[NERF_COLOR_HID];

    float w_rgb_out[3 * NERF_COLOR_HID];
    float b_rgb_out[3];
};

struct NerfRay {
    float ox, oy, oz;
    float dx, dy, dz;
    float t_near, t_far;
};

void nerf_encode_pos(const float p[3], float out[NERF_POS_ENC_DIM]);
void nerf_encode_dir(const float d[3], float out[NERF_DIR_ENC_DIM]);

void nerf_init_mlp(NerfMlp *mlp, uint64_t seed);
void nerf_eval_point(
    const NerfMlp *mlp,
    const float pos_enc[NERF_POS_ENC_DIM],
    const float dir_enc[NERF_DIR_ENC_DIM],
    const float raw_pos[3],
    float *out_sigma,
    float out_rgb[3]
);

extern "C" {
int32_t nerf_eval_ray_kernel(int32_t ray_idx, const NerfMlp *mlp, const NerfRay *ray, float *out_rgbd);
void nerf_throw_bad_ray(int32_t ray_idx) __attribute__((noreturn));
int32_t nerf_run_checked_ray(int32_t ray_idx, const NerfMlp *mlp, const NerfRay *ray, float *out_rgbd);
}

#endif
