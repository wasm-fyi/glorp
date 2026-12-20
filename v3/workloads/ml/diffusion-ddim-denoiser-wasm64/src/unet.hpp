#pragma once

#include "tensor.hpp"
#include "schedule.hpp"

namespace ddim {

static constexpr int LATENT_C = 4;
static constexpr int LATENT_H = 16;
static constexpr int LATENT_W = 16;

static constexpr int CH0 = 16;
static constexpr int CH1 = 32;
static constexpr int CH2 = 64;

struct ResBlock {
    int in_c = 0;
    int out_c = 0;
    GroupNormParams norm1;
    Conv2dParams conv1;
    LinearParams time_film; // TIME_EMB_DIM -> 2 * out_c (scale, shift)
    GroupNormParams norm2;
    Conv2dParams conv2;
    Conv2dParams skip_proj; // used only when in_c != out_c

    void init(int in_c_, int out_c_, int groups, Rng& rng);
    void forward(const Tensor& in, const float* temb, Tensor& out, Tensor& tmp1, Tensor& tmp2) const;
};

struct AttnBlock {
    int channels = 0;
    int num_heads = 4;
    GroupNormParams norm;
    Conv2dParams qkv;
    Conv2dParams proj;

    void init(int ch, int groups, int heads, Rng& rng);
    void forward(const Tensor& in, Tensor& out, float* scratch) const;
};

// 3-scale Residual Attention UNet with Sinusoidal Timestep FiLM Conditioning
struct DiffusionUNet {
    TimeEmbedder time_embed;

    // Input stem
    Conv2dParams conv_in;

    // Encoder Stage 0 (16x16, CH0=16)
    ResBlock enc0_res1;
    ResBlock enc0_res2;
    Conv2dParams down0; // 16x16 -> 8x8, 16 -> 32

    // Encoder Stage 1 (8x8, CH1=32)
    ResBlock enc1_res1;
    AttnBlock enc1_attn;
    Conv2dParams down1; // 8x8 -> 4x4, 32 -> 64

    // Bottleneck (4x4, CH2=64)
    ResBlock mid_res1;
    AttnBlock mid_attn;
    ResBlock mid_res2;

    // Decoder Stage 1 (8x8, CH1=32)
    Conv2dParams up1_conv; // 64 -> 32 after 2x upsample
    ResBlock dec1_res1;    // concat 64 -> 32
    AttnBlock dec1_attn;

    // Decoder Stage 0 (16x16, CH0=16)
    Conv2dParams up0_conv; // 32 -> 16 after 2x upsample
    ResBlock dec0_res1;    // concat 32 -> 16
    ResBlock dec0_res2;    // 16 -> 16

    // Output head
    GroupNormParams norm_out;
    Conv2dParams conv_out; // 16 -> 4

    // Reusable activation scratch buffers (allocated once per benchmark() invocation)
    Tensor h0_a, h0_b, skip0, cat0;
    Tensor h1_a, h1_b, skip1, cat1, up1_buf;
    Tensor h2_a, h2_b;
    Tensor up0_buf;
    Tensor tmp0_a, tmp0_b;
    Tensor tmp1_a, tmp1_b;
    Tensor tmp2_a, tmp2_b;
    float* attn_scratch = nullptr;

    void init(Rng& rng);
    void forward(const Tensor& x_t, int timestep, const float* cond_vec, Tensor& eps_out);
};

} // namespace ddim
