#include "kalman_nr.h"
#include "xxhash.h"

uint64_t benchmark(void) {
    glorp_heap_reset();
    kalman_mem_reset();

    KalmanContext ctx;
    ctx.noisy_frame = (float *)glorp_malloc(FRAME_PIXELS * sizeof(float));
    ctx.clean_frame = (float *)glorp_malloc(FRAME_PIXELS * sizeof(float));
    ctx.denoised_frame = (float *)glorp_malloc(FRAME_PIXELS * sizeof(float));
    ctx.x_est = (float *)glorp_malloc(FRAME_PIXELS * sizeof(float));
    ctx.p_var = (float *)glorp_malloc(FRAME_PIXELS * sizeof(float));
    ctx.prev_raw = (float *)glorp_malloc(FRAME_PIXELS * sizeof(float));
    ctx.sad_gate = (float *)glorp_malloc(FRAME_PIXELS * sizeof(float));

    ctx.rng = 0x51a7c9e2408d3f11ULL;
    ctx.digest = glorp_fnv1a64_init();
    ctx.noisy_mse_sum = 0.0;
    ctx.denoised_mse_sum = 0.0;
    ctx.static_noise_var_sum = 0.0;
    ctx.static_pixel_count = 0;
    ctx.motion_gated_blocks = 0;

    ctx.cfg.meas_noise_var = 132.25f;      /* 11.5^2 */
    ctx.cfg.proc_noise_static = 0.75f;
    ctx.cfg.proc_noise_motion = 480.0f;
    ctx.cfg.sad_low = 14.5f;
    ctx.cfg.sad_high = 34.0f;
    ctx.cfg.var_min = 4.0f;
    ctx.cfg.var_max = 260.0f;

    uint64_t h = run_temporal_nr_pipeline(&ctx, 0);

    /* Reload final Kalman state from secondary memory and fold metrics into digest */
    kalman_state_load(ctx.x_est, ctx.p_var, ctx.prev_raw);
    uint64_t var_hash = XXH64(ctx.p_var, FRAME_PIXELS * sizeof(float), 0x70566172ULL);
    h = glorp_fnv1a64_u64(h, var_hash);
    h = glorp_fnv1a64_u64(h, (uint64_t)kalman_frames_committed());
    h = glorp_fnv1a64_u64(h, ctx.motion_gated_blocks);
    h = glorp_fnv1a64_u64(h, (uint64_t)(ctx.denoised_mse_sum * 100.0));
    h = glorp_fnv1a64_u64(h, (uint64_t)(ctx.noisy_mse_sum * 100.0));
    h = glorp_fnv1a64_u64(h, ctx.static_pixel_count);
    return h;
}
