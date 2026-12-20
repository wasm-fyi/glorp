#include "schedule.hpp"
#include <math.h>

namespace ddim {

void NoiseSchedule::init_cosine(float s) {
    float f0 = cosf((s / (1.0f + s)) * static_cast<float>(M_PI) * 0.5f);
    f0 = f0 * f0;

    float prev_ab = 1.0f;
    for (int t = 0; t < NUM_TRAIN_TIMESTEPS; ++t) {
        float frac = static_cast<float>(t + 1) / static_cast<float>(NUM_TRAIN_TIMESTEPS);
        float c = cosf(((frac + s) / (1.0f + s)) * static_cast<float>(M_PI) * 0.5f);
        float ab = (c * c) / f0;
        if (ab < 1e-4f) ab = 1e-4f;
        if (ab > 0.9999f) ab = 0.9999f;

        float beta = 1.0f - (ab / prev_ab);
        if (beta < 1e-4f) beta = 1e-4f;
        if (beta > 0.999f) beta = 0.999f;

        betas[t] = beta;
        alphas[t] = 1.0f - beta;
        alpha_cumprod[t] = ab;
        sqrt_alpha_cumprod[t] = sqrtf(ab);
        sqrt_one_minus_alpha_cumprod[t] = sqrtf(1.0f - ab);
        prev_ab = ab;
    }
}

void TimeEmbedder::init(Rng& rng) {
    fc1.init(SINUSOIDAL_DIM, TIME_EMB_DIM, rng, 1.0f);
    fc2.init(TIME_EMB_DIM, TIME_EMB_DIM, rng, 1.0f);
    cond_proj.init(SINUSOIDAL_DIM, TIME_EMB_DIM, rng, 0.8f);
}

void TimeEmbedder::embed(int timestep, const float* cond_vec, float* out_temb) const {
    constexpr int HALF = SINUSOIDAL_DIM / 2;
    float sin_emb[SINUSOIDAL_DIM];
    const float log_max_period = logf(10000.0f);

    for (int i = 0; i < HALF; ++i) {
        float freq = expf(-log_max_period * static_cast<float>(i) / static_cast<float>(HALF));
        float arg = static_cast<float>(timestep) * freq;
        sin_emb[i] = cosf(arg);
        sin_emb[HALF + i] = sinf(arg);
    }

    float h1[TIME_EMB_DIM];
    linear_forward(sin_emb, fc1, h1);
    silu_inplace(h1, TIME_EMB_DIM);
    linear_forward(h1, fc2, out_temb);

    // Add projected conditioning vector (CFG text/class embedding)
    float cond_emb[TIME_EMB_DIM];
    linear_forward(cond_vec, cond_proj, cond_emb);
    for (int i = 0; i < TIME_EMB_DIM; i += 4) {
        v128_t a = wasm_v128_load(out_temb + i);
        v128_t b = wasm_v128_load(cond_emb + i);
        wasm_v128_store(out_temb + i, wasm_f32x4_add(a, b));
    }
    silu_inplace(out_temb, TIME_EMB_DIM);
}

StepStats ddim_reverse_step(const NoiseSchedule& sched,
                            int t,
                            int t_prev,
                            float guidance_scale,
                            const Tensor& eps_uncond,
                            const Tensor& eps_cond,
                            Tensor& x_t,
                            Tensor& x0_pred_out) {
    const float sqrt_at = sched.sqrt_alpha_cumprod[t];
    const float sqrt_one_minus_at = sched.sqrt_one_minus_alpha_cumprod[t];
    const float inv_sqrt_at = 1.0f / sqrt_at;

    const float sqrt_at_prev = (t_prev >= 0) ? sched.sqrt_alpha_cumprod[t_prev] : 1.0f;
    const float sqrt_one_minus_at_prev = (t_prev >= 0) ? sched.sqrt_one_minus_alpha_cumprod[t_prev] : 0.0f;

    const v128_t v_cfg = wasm_f32x4_splat(guidance_scale);
    const v128_t v_s1ma = wasm_f32x4_splat(sqrt_one_minus_at);
    const v128_t v_inv_sa = wasm_f32x4_splat(inv_sqrt_at);
    const v128_t v_sa_prev = wasm_f32x4_splat(sqrt_at_prev);
    const v128_t v_s1ma_prev = wasm_f32x4_splat(sqrt_one_minus_at_prev);
    const v128_t v_lo = wasm_f32x4_splat(-4.0f);
    const v128_t v_hi = wasm_f32x4_splat(4.0f);

    const int n = x_t.numel();
    float x0_sq = 0.0f;
    float xt_sq = 0.0f;
    float eps_sq = 0.0f;
    bool all_finite = true;

    for (int i = 0; i < n; i += 4) {
        v128_t eu = wasm_v128_load(eps_uncond.data + i);
        v128_t ec = wasm_v128_load(eps_cond.data + i);
        // CFG guided noise prediction: eps = eu + w * (ec - eu)
        v128_t eps = wasm_f32x4_add(eu, wasm_f32x4_mul(v_cfg, wasm_f32x4_sub(ec, eu)));

        v128_t xt = wasm_v128_load(x_t.data + i);
        // Predicted clean latent: x0 = (xt - sqrt(1 - alpha_t) * eps) / sqrt(alpha_t)
        v128_t x0 = wasm_f32x4_mul(wasm_f32x4_sub(xt, wasm_f32x4_mul(v_s1ma, eps)), v_inv_sa);
        // Dynamic clamping for sampling stability
        x0 = wasm_f32x4_min(wasm_f32x4_max(x0, v_lo), v_hi);
        wasm_v128_store(x0_pred_out.data + i, x0);

        // Deterministic DDIM step (eta = 0): x_{t_prev} = sqrt(alpha_prev)*x0 + sqrt(1 - alpha_prev)*eps
        v128_t x_next = wasm_f32x4_add(wasm_f32x4_mul(v_sa_prev, x0), wasm_f32x4_mul(v_s1ma_prev, eps));
        wasm_v128_store(x_t.data + i, x_next);

        for (int lane = 0; lane < 4; ++lane) {
            float v0 = x0_pred_out.data[i + lane];
            float vn = x_t.data[i + lane];
            float ve = (lane == 0) ? wasm_f32x4_extract_lane(eps, 0) :
                       (lane == 1) ? wasm_f32x4_extract_lane(eps, 1) :
                       (lane == 2) ? wasm_f32x4_extract_lane(eps, 2) :
                                     wasm_f32x4_extract_lane(eps, 3);
            if (!isfinite(v0) || !isfinite(vn) || !isfinite(ve)) {
                all_finite = false;
            }
            x0_sq += v0 * v0;
            xt_sq += vn * vn;
            eps_sq += ve * ve;
        }
    }

    return StepStats{sqrtf(x0_sq), sqrtf(xt_sq), sqrtf(eps_sq), all_finite};
}

} // namespace ddim
