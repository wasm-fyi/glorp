#pragma once

#include "tensor.hpp"

namespace ddim {

static constexpr int NUM_TRAIN_TIMESTEPS = 1000;
static constexpr int SINUSOIDAL_DIM = 32;
static constexpr int TIME_EMB_DIM = 64;

// Precomputed DDIM cosine noise schedule (Nichol & Dhariwal / Song et al. 2020)
struct NoiseSchedule {
    float betas[NUM_TRAIN_TIMESTEPS];
    float alphas[NUM_TRAIN_TIMESTEPS];
    float alpha_cumprod[NUM_TRAIN_TIMESTEPS];
    float sqrt_alpha_cumprod[NUM_TRAIN_TIMESTEPS];
    float sqrt_one_minus_alpha_cumprod[NUM_TRAIN_TIMESTEPS];

    void init_cosine(float s = 0.008f);
};

// Sinusoidal timestep embedding + 2-layer SiLU MLP + conditioning projection
struct TimeEmbedder {
    LinearParams fc1;
    LinearParams fc2;
    LinearParams cond_proj;

    void init(Rng& rng);
    void embed(int timestep, const float* cond_vec, float* out_temb) const;
};

// Diagnostics from a single DDIM reverse denoising step
struct StepStats {
    float x0_l2;
    float xt_l2;
    float eps_l2;
    bool finite;
};

// Perform one deterministic DDIM reverse step (t -> t_prev, eta = 0.0) with
// Classifier-Free Guidance (CFG) blending and dynamic clipping of x0_pred.
StepStats ddim_reverse_step(const NoiseSchedule& sched,
                            int t,
                            int t_prev,
                            float guidance_scale,
                            const Tensor& eps_uncond,
                            const Tensor& eps_cond,
                            Tensor& x_t,
                            Tensor& x0_pred_out);

} // namespace ddim
