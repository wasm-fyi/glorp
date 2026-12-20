#include "unet.hpp"
#include "schedule.hpp"
#include "tensor.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

#include <stdint.h>

static inline int32_t quant_f32_sat(float v) {
    float scaled = v * 10000.0f;
    // Saturating conversion to i32 (emits Wasm 2.0 i32.trunc_sat_f32_s)
    if (scaled > 2147483520.0f) return 2147483647;
    if (scaled < -2147483648.0f) return -2147483647 - 1;
    return static_cast<int32_t>(scaled);
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    ddim::Rng weight_rng(0xD1FF051020260001ULL);
    ddim::Rng sample_rng(0xD1FF051020260099ULL);

    // 1. Initialize DDIM cosine noise schedule (T = 1000) and Residual Attention UNet
    ddim::NoiseSchedule sched;
    sched.init_cosine(0.008f);

    ddim::DiffusionUNet* unet =
        static_cast<ddim::DiffusionUNet*>(glorp_malloc(sizeof(ddim::DiffusionUNet)));
    unet->init(weight_rng);

    // 2. Prepare conditional & unconditional prompt embeddings for Classifier-Free Guidance
    float cond_vec[ddim::SINUSOIDAL_DIM];
    float uncond_vec[ddim::SINUSOIDAL_DIM];
    for (int i = 0; i < ddim::SINUSOIDAL_DIM; ++i) {
        cond_vec[i] = sample_rng.next_normal() * 0.5f;
        uncond_vec[i] = 0.0f;
    }

    // 3. Initial Gaussian latent x_T ~ N(0, I) and working prediction buffers
    ddim::Tensor x_t = ddim::Tensor::alloc(ddim::LATENT_C, ddim::LATENT_H, ddim::LATENT_W);
    ddim::Tensor eps_uncond = ddim::Tensor::alloc(ddim::LATENT_C, ddim::LATENT_H, ddim::LATENT_W);
    ddim::Tensor eps_cond = ddim::Tensor::alloc(ddim::LATENT_C, ddim::LATENT_H, ddim::LATENT_W);
    ddim::Tensor x0_pred = ddim::Tensor::alloc(ddim::LATENT_C, ddim::LATENT_H, ddim::LATENT_W);
    x_t.fill_normal(sample_rng, 1.0f);

    // 4. Multi-step deterministic DDIM reverse trajectory (8 strided steps with CFG w=3.5)
    static constexpr int NUM_STEPS = 8;
    static constexpr int TIMESTEPS[NUM_STEPS] = {950, 820, 690, 560, 430, 300, 170, 40};
    constexpr float GUIDANCE_SCALE = 3.5f;

    XXH64_state_t* hasher = XXH64_createState();
    XXH64_reset(hasher, 0x2026D1FFULL);

    int32_t quant_buf[ddim::LATENT_C * ddim::LATENT_H * ddim::LATENT_W];

    for (int s = 0; s < NUM_STEPS; ++s) {
        const int t = TIMESTEPS[s];
        const int t_prev = (s + 1 < NUM_STEPS) ? TIMESTEPS[s + 1] : -1;

        // Classifier-Free Guidance dual UNet pass (unconditional + conditional)
        unet->forward(x_t, t, uncond_vec, eps_uncond);
        unet->forward(x_t, t, cond_vec, eps_cond);

        ddim::StepStats st = ddim::ddim_reverse_step(
            sched, t, t_prev, GUIDANCE_SCALE, eps_uncond, eps_cond, x_t, x0_pred
        );
        if (!st.finite) {
            return 0xDEAD000100000000ULL | static_cast<uint64_t>(s);
        }

        int32_t step_diag[4] = {
            t,
            quant_f32_sat(st.x0_l2),
            quant_f32_sat(st.xt_l2),
            quant_f32_sat(st.eps_l2),
        };
        XXH64_update(hasher, step_diag, sizeof(step_diag));
    }

    // 5. Quantize final denoised latent x_0 and fold via vendored xxHash64
    const int n = x_t.numel();
    for (int i = 0; i < n; ++i) {
        quant_buf[i] = quant_f32_sat(x_t.data[i]);
    }
    XXH64_update(hasher, quant_buf, sizeof(quant_buf));

    uint64_t digest = XXH64_digest(hasher);
    XXH64_freeState(hasher);
    return digest;
}
