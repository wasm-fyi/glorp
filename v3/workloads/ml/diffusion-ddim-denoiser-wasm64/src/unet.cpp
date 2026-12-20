#include "unet.hpp"

namespace ddim {

void ResBlock::init(int in_c_, int out_c_, int groups, Rng& rng) {
    in_c = in_c_;
    out_c = out_c_;
    norm1.init(in_c_, groups, rng);
    conv1.init(in_c_, out_c_, 3, 1, 1, rng, 0.9f);
    time_film.init(TIME_EMB_DIM, 2 * out_c_, rng, 0.25f);
    norm2.init(out_c_, groups, rng);
    conv2.init(out_c_, out_c_, 3, 1, 1, rng, 0.35f);
    if (in_c_ != out_c_) {
        skip_proj.init(in_c_, out_c_, 1, 1, 0, rng, 0.9f);
    }
}

void ResBlock::forward(const Tensor& in, const float* temb, Tensor& out, Tensor& tmp1, Tensor& tmp2) const {
    // 1. GroupNorm -> SiLU -> Conv3x3
    Tensor t1{tmp1.data, in_c, in.h, in.w};
    Tensor t2{tmp2.data, out_c, in.h, in.w};

    group_norm_forward(in, norm1, t1, true);
    conv2d_forward(t1, conv1, t2);

    // 2. FiLM timestep conditioning (scale + shift) -> GroupNorm -> SiLU -> Conv3x3
    float film[2 * CH2];
    linear_forward(temb, time_film, film);
    const float* scale = film;
    const float* shift = film + out_c;

    Tensor t1_out{tmp1.data, out_c, in.h, in.w};
    group_norm_film_silu(t2, norm2, scale, shift, t1_out);
    conv2d_forward(t1_out, conv2, out);

    // 3. Residual skip connection
    if (in_c != out_c) {
        conv2d_forward(in, skip_proj, t2);
        add_residual(out, t2);
    } else {
        add_residual(out, in);
    }
}

void AttnBlock::init(int ch, int groups, int heads, Rng& rng) {
    channels = ch;
    num_heads = heads;
    norm.init(ch, groups, rng);
    qkv.init(ch, 3 * ch, 1, 1, 0, rng, 0.8f);
    proj.init(ch, ch, 1, 1, 0, rng, 0.35f);
}

void AttnBlock::forward(const Tensor& in, Tensor& out, float* scratch) const {
    spatial_self_attention(in, norm, qkv, proj, num_heads, out, scratch);
}

void DiffusionUNet::init(Rng& rng) {
    time_embed.init(rng);

    conv_in.init(LATENT_C, CH0, 3, 1, 1, rng, 0.9f);

    // Encoder 0 (16x16, 16 ch, 4 groups)
    enc0_res1.init(CH0, CH0, 4, rng);
    enc0_res2.init(CH0, CH0, 4, rng);
    down0.init(CH0, CH1, 3, 2, 1, rng, 0.9f);

    // Encoder 1 (8x8, 32 ch, 8 groups)
    enc1_res1.init(CH1, CH1, 8, rng);
    enc1_attn.init(CH1, 8, 4, rng);
    down1.init(CH1, CH2, 3, 2, 1, rng, 0.9f);

    // Bottleneck (4x4, 64 ch, 8 groups)
    mid_res1.init(CH2, CH2, 8, rng);
    mid_attn.init(CH2, 8, 4, rng);
    mid_res2.init(CH2, CH2, 8, rng);

    // Decoder 1 (8x8, 32 ch)
    up1_conv.init(CH2, CH1, 3, 1, 1, rng, 0.9f);
    dec1_res1.init(CH1 * 2, CH1, 8, rng);
    dec1_attn.init(CH1, 8, 4, rng);

    // Decoder 0 (16x16, 16 ch)
    up0_conv.init(CH1, CH0, 3, 1, 1, rng, 0.9f);
    dec0_res1.init(CH0 * 2, CH0, 4, rng);
    dec0_res2.init(CH0, CH0, 4, rng);

    // Output head
    norm_out.init(CH0, 4, rng);
    conv_out.init(CH0, LATENT_C, 3, 1, 1, rng, 0.45f);

    // Allocate reusable activation buffers
    h0_a = Tensor::alloc(CH0, LATENT_H, LATENT_W);
    h0_b = Tensor::alloc(CH0, LATENT_H, LATENT_W);
    skip0 = Tensor::alloc(CH0, LATENT_H, LATENT_W);
    cat0 = Tensor::alloc(CH0 * 2, LATENT_H, LATENT_W);
    up0_buf = Tensor::alloc(CH1, LATENT_H, LATENT_W);
    tmp0_a = Tensor::alloc(CH0 * 2, LATENT_H, LATENT_W);
    tmp0_b = Tensor::alloc(CH0 * 2, LATENT_H, LATENT_W);

    h1_a = Tensor::alloc(CH1, LATENT_H / 2, LATENT_W / 2);
    h1_b = Tensor::alloc(CH1, LATENT_H / 2, LATENT_W / 2);
    skip1 = Tensor::alloc(CH1, LATENT_H / 2, LATENT_W / 2);
    cat1 = Tensor::alloc(CH1 * 2, LATENT_H / 2, LATENT_W / 2);
    up1_buf = Tensor::alloc(CH2, LATENT_H / 2, LATENT_W / 2);
    tmp1_a = Tensor::alloc(CH1 * 2, LATENT_H / 2, LATENT_W / 2);
    tmp1_b = Tensor::alloc(CH1 * 2, LATENT_H / 2, LATENT_W / 2);

    h2_a = Tensor::alloc(CH2, LATENT_H / 4, LATENT_W / 4);
    h2_b = Tensor::alloc(CH2, LATENT_H / 4, LATENT_W / 4);
    tmp2_a = Tensor::alloc(CH2, LATENT_H / 4, LATENT_W / 4);
    tmp2_b = Tensor::alloc(CH2, LATENT_H / 4, LATENT_W / 4);

    // Largest attention scratch: 5*C*N + N for (C=32, N=64) => 10304 floats
    size_t attn_floats = 5 * CH1 * 64 + 64;
    attn_scratch = static_cast<float*>(glorp_malloc(attn_floats * sizeof(float)));
}

void DiffusionUNet::forward(const Tensor& x_t, int timestep, const float* cond_vec, Tensor& eps_out) {
    float temb[TIME_EMB_DIM];
    time_embed.embed(timestep, cond_vec, temb);

    // Input stem: 4 -> 16 @ 16x16
    conv2d_forward(x_t, conv_in, h0_a);

    // Encoder Stage 0 @ 16x16
    enc0_res1.forward(h0_a, temb, h0_b, tmp0_a, tmp0_b);
    enc0_res2.forward(h0_b, temb, skip0, tmp0_a, tmp0_b);
    conv2d_forward(skip0, down0, h1_a); // -> 32 @ 8x8

    // Encoder Stage 1 @ 8x8
    enc1_res1.forward(h1_a, temb, h1_b, tmp1_a, tmp1_b);
    enc1_attn.forward(h1_b, skip1, attn_scratch);
    conv2d_forward(skip1, down1, h2_a); // -> 64 @ 4x4

    // Bottleneck @ 4x4
    mid_res1.forward(h2_a, temb, h2_b, tmp2_a, tmp2_b);
    mid_attn.forward(h2_b, h2_a, attn_scratch);
    mid_res2.forward(h2_a, temb, h2_b, tmp2_a, tmp2_b);

    // Decoder Stage 1 @ 8x8
    upsample_nearest_2x(h2_b, up1_buf);
    conv2d_forward(up1_buf, up1_conv, h1_a);
    concat_channels(h1_a, skip1, cat1);
    dec1_res1.forward(cat1, temb, h1_b, tmp1_a, tmp1_b);
    dec1_attn.forward(h1_b, h1_a, attn_scratch);

    // Decoder Stage 0 @ 16x16
    upsample_nearest_2x(h1_a, up0_buf);
    conv2d_forward(up0_buf, up0_conv, h0_a);
    concat_channels(h0_a, skip0, cat0);
    dec0_res1.forward(cat0, temb, h0_b, tmp0_a, tmp0_b);
    dec0_res2.forward(h0_b, temb, h0_a, tmp0_a, tmp0_b);

    // Output head: GroupNorm -> SiLU -> Conv3x3 (16 -> 4)
    group_norm_forward(h0_a, norm_out, h0_b, true);
    conv2d_forward(h0_b, conv_out, eps_out);
}

} // namespace ddim
