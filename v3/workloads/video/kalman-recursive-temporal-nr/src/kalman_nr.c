#include "kalman_nr.h"
#include "xxhash.h"
#include <wasm_simd128.h>

void compute_block_sad_motion_gate(const float *curr, const float *prev,
                                   float *sad_gate_out, const KalmanConfig *cfg,
                                   uint64_t *gated_blocks_out) {
    const float inv_range = 1.0f / (cfg->sad_high - cfg->sad_low);
    const v128_t v_zero = wasm_f32x4_splat(0.0f);
    const v128_t v_one = wasm_f32x4_splat(1.0f);
    const v128_t v_low = wasm_f32x4_splat(cfg->sad_low);
    const v128_t v_inv_range = wasm_f32x4_splat(inv_range);

    uint64_t gated = 0;

    for (int by = 0; by < BLOCKS_Y; by++) {
        int y0 = by * BLOCK_SIZE;
        for (int bx = 0; bx < BLOCKS_X; bx++) {
            int x0 = bx * BLOCK_SIZE;
            v128_t sad_acc = v_zero;
            for (int dy = 0; dy < BLOCK_SIZE; dy++) {
                int off = (y0 + dy) * FRAME_W + x0;
                v128_t c4 = wasm_v128_load(&curr[off]);
                v128_t p4 = wasm_v128_load(&prev[off]);
                v128_t diff = wasm_f32x4_abs(wasm_f32x4_sub(c4, p4));
                sad_acc = wasm_f32x4_add(sad_acc, diff);
            }
            /* Horizontal sum of 4x4 block absolute differences -> average per-pixel SAD */
            float sad_sum = wasm_f32x4_extract_lane(sad_acc, 0)
                          + wasm_f32x4_extract_lane(sad_acc, 1)
                          + wasm_f32x4_extract_lane(sad_acc, 2)
                          + wasm_f32x4_extract_lane(sad_acc, 3);
            float avg_sad = sad_sum * (1.0f / 16.0f);

            /* Soft motion gate in [0, 1] using relaxed min/max + FMA */
            v128_t v_sad = wasm_f32x4_splat(avg_sad);
            v128_t w = wasm_f32x4_relaxed_madd(wasm_f32x4_sub(v_sad, v_low), v_inv_range, v_zero);
            w = wasm_f32x4_relaxed_min(v_one, wasm_f32x4_relaxed_max(v_zero, w));
            float gate = wasm_f32x4_extract_lane(w, 0);
            if (gate > 0.25f) {
                gated++;
            }

            /* Broadcast motion gate to the 4x4 block pixels */
            for (int dy = 0; dy < BLOCK_SIZE; dy++) {
                wasm_v128_store(&sad_gate_out[(y0 + dy) * FRAME_W + x0], w);
            }
        }
    }
    *gated_blocks_out += gated;
}

void kalman_update_frame_simd(const float *curr, const float *sad_gate,
                              float *x_est, float *p_var, float *denoised_out,
                              const KalmanConfig *cfg) {
    const v128_t v_r = wasm_f32x4_splat(cfg->meas_noise_var);
    const v128_t v_q_static = wasm_f32x4_splat(cfg->proc_noise_static);
    const v128_t v_q_delta = wasm_f32x4_splat(cfg->proc_noise_motion - cfg->proc_noise_static);
    const v128_t v_pmin = wasm_f32x4_splat(cfg->var_min);
    const v128_t v_pmax = wasm_f32x4_splat(cfg->var_max);
    const v128_t v_one = wasm_f32x4_splat(1.0f);

    for (int i = 0; i < FRAME_PIXELS; i += 4) {
        v128_t z = wasm_v128_load(&curr[i]);
        v128_t gate = wasm_v128_load(&sad_gate[i]);
        v128_t x_prev = wasm_v128_load(&x_est[i]);
        v128_t p_prev = wasm_v128_load(&p_var[i]);

        /* Adaptive process noise: Q = Q_static + gate * (Q_motion - Q_static) */
        v128_t q_adapt = wasm_f32x4_relaxed_madd(gate, v_q_delta, v_q_static);
        v128_t p_pred = wasm_f32x4_add(p_prev, q_adapt);

        /* Kalman gain: K = p_pred / (p_pred + R) */
        v128_t k_gain = wasm_f32x4_div(p_pred, wasm_f32x4_add(p_pred, v_r));

        /* Posterior state: x_new = x_prev + K * (z - x_prev) via relaxed madd */
        v128_t innov = wasm_f32x4_sub(z, x_prev);
        v128_t x_new = wasm_f32x4_relaxed_madd(k_gain, innov, x_prev);

        /* Posterior variance: p_new = clamp((1 - K) * p_pred, var_min, var_max) */
        v128_t one_minus_k = wasm_f32x4_sub(v_one, k_gain);
        v128_t p_new = wasm_f32x4_mul(one_minus_k, p_pred);
        p_new = wasm_f32x4_relaxed_min(v_pmax, wasm_f32x4_relaxed_max(v_pmin, p_new));

        wasm_v128_store(&x_est[i], x_new);
        wasm_v128_store(&p_var[i], p_new);
        wasm_v128_store(&denoised_out[i], x_new);
    }
}

uint64_t run_temporal_nr_pipeline(KalmanContext *ctx, int frame_idx) {
    if (frame_idx >= NUM_FRAMES) {
        return ctx->digest;
    }

    synthesize_camera_frame(frame_idx, ctx->clean_frame, ctx->noisy_frame, &ctx->rng);

    if (frame_idx == 0) {
        /* Cold start: initialize posterior mean to frame 0 measurement and variance to R */
        for (int i = 0; i < FRAME_PIXELS; i++) {
            ctx->x_est[i] = ctx->noisy_frame[i];
            ctx->p_var[i] = ctx->cfg.meas_noise_var;
            ctx->prev_raw[i] = ctx->noisy_frame[i];
            ctx->denoised_frame[i] = ctx->noisy_frame[i];
        }
        kalman_state_store(ctx->x_est, ctx->p_var, ctx->prev_raw);
    } else {
        /* Load persistent Kalman posterior state from secondary Wasm memory */
        kalman_state_load(ctx->x_est, ctx->p_var, ctx->prev_raw);

        compute_block_sad_motion_gate(ctx->noisy_frame, ctx->prev_raw,
                                      ctx->sad_gate, &ctx->cfg,
                                      &ctx->motion_gated_blocks);

        kalman_update_frame_simd(ctx->noisy_frame, ctx->sad_gate,
                                 ctx->x_est, ctx->p_var, ctx->denoised_frame,
                                 &ctx->cfg);

        kalman_state_store(ctx->x_est, ctx->p_var, ctx->noisy_frame);
    }

    /* Accumulate quantitative NR quality metrics and frame digest */
    double n_mse = 0.0;
    double d_mse = 0.0;
    for (int i = 0; i < FRAME_PIXELS; i++) {
        double c = (double)ctx->clean_frame[i];
        double dn = (double)ctx->noisy_frame[i] - c;
        double dd = (double)ctx->denoised_frame[i] - c;
        n_mse += dn * dn;
        d_mse += dd * dd;
        if (frame_idx > 0 && ctx->sad_gate[i] < 0.05f) {
            ctx->static_noise_var_sum += (double)ctx->p_var[i];
            ctx->static_pixel_count++;
        }
    }
    ctx->noisy_mse_sum += n_mse / (double)FRAME_PIXELS;
    ctx->denoised_mse_sum += d_mse / (double)FRAME_PIXELS;

    uint64_t fh = XXH64(ctx->denoised_frame, FRAME_PIXELS * sizeof(float), 0x4b414c4dULL + (uint64_t)frame_idx);
    ctx->digest = glorp_fnv1a64_u64(ctx->digest, fh);

    __attribute__((musttail))
    return run_temporal_nr_pipeline(ctx, frame_idx + 1);
}
