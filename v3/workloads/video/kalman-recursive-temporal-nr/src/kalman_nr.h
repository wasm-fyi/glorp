#ifndef KALMAN_NR_H
#define KALMAN_NR_H

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

#define FRAME_W 160
#define FRAME_H 120
#define FRAME_PIXELS (FRAME_W * FRAME_H)
#define BLOCK_SIZE 4
#define BLOCKS_X (FRAME_W / BLOCK_SIZE)
#define BLOCKS_Y (FRAME_H / BLOCK_SIZE)
#define NUM_FRAMES 16

typedef struct {
    float meas_noise_var;   /* R: camera sensor noise variance */
    float proc_noise_static;/* Q_min: static background process noise */
    float proc_noise_motion;/* Q_max: motion-gate process noise */
    float sad_low;          /* SAD threshold below which block is static */
    float sad_high;         /* SAD threshold above which block is moving */
    float var_min;          /* Minimum posterior variance clamp */
    float var_max;          /* Maximum posterior variance clamp */
} KalmanConfig;

typedef struct {
    float *noisy_frame;
    float *clean_frame;
    float *denoised_frame;
    float *x_est;
    float *p_var;
    float *prev_raw;
    float *sad_gate;
    uint64_t rng;
    uint64_t digest;
    double noisy_mse_sum;
    double denoised_mse_sum;
    double static_noise_var_sum;
    uint64_t static_pixel_count;
    uint64_t motion_gated_blocks;
    KalmanConfig cfg;
} KalmanContext;

/* Multi-memory external state store (src/kalman_mem.wat) */
void kalman_mem_reset(void);
void kalman_state_load(float *x_dst, float *p_dst, float *prev_dst);
void kalman_state_store(const float *x_src, const float *p_src, const float *prev_src);
int32_t kalman_frames_committed(void);

/* Scene generator (src/scene.c) */
void synthesize_camera_frame(int frame_idx, float *clean_out, float *noisy_out, uint64_t *rng);

/* Kalman NR kernels (src/kalman_nr.c) */
void compute_block_sad_motion_gate(const float *curr, const float *prev,
                                   float *sad_gate_out, const KalmanConfig *cfg,
                                   uint64_t *gated_blocks_out);
void kalman_update_frame_simd(const float *curr, const float *sad_gate,
                              float *x_est, float *p_var, float *denoised_out,
                              const KalmanConfig *cfg);
uint64_t run_temporal_nr_pipeline(KalmanContext *ctx, int frame_idx);

#endif /* KALMAN_NR_H */
