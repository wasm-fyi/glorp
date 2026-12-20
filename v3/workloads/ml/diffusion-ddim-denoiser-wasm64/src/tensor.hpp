#pragma once

#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

namespace ddim {

// Deterministic SplitMix64 + Box-Muller Gaussian PRNG
struct Rng {
    uint64_t state;
    explicit Rng(uint64_t seed) : state(seed) {}

    uint64_t next_u64() {
        return glorp_splitmix64(&state);
    }

    // Uniform float in (0, 1)
    float next_uniform() {
        uint32_t u = static_cast<uint32_t>(next_u64() >> 40);
        return (static_cast<float>(u) + 0.5f) * (1.0f / 16777216.0f);
    }

    // Standard normal N(0, 1) via Box-Muller
    float next_normal();
};

// Lightweight non-owning / arena-backed 3D CHW feature map tensor
struct Tensor {
    float* data = nullptr;
    int c = 0;
    int h = 0;
    int w = 0;

    int numel() const { return c * h * w; }
    int hw() const { return h * w; }

    static Tensor alloc(int c_, int h_, int w_);
    void fill_zero();
    void fill_normal(Rng& rng, float scale);
    void fill_const(float val);
};

// Learned layer parameter structs (arena-allocated)
struct GroupNormParams {
    int channels = 0;
    int groups = 0;
    float* gamma = nullptr;
    float* beta = nullptr;

    void init(int ch, int num_groups, Rng& rng);
};

struct Conv2dParams {
    int in_c = 0;
    int out_c = 0;
    int k = 0;       // 1 or 3
    int stride = 1;  // 1 or 2
    int pad = 0;     // 0 or 1
    float* weight = nullptr; // [out_c, in_c, k, k]
    float* bias = nullptr;   // [out_c]

    void init(int in_c_, int out_c_, int k_, int stride_, int pad_, Rng& rng, float gain = 1.0f);
};

struct LinearParams {
    int in_dim = 0;
    int out_dim = 0;
    float* weight = nullptr; // [out_dim, in_dim]
    float* bias = nullptr;   // [out_dim]

    void init(int in_d, int out_d, Rng& rng, float gain = 1.0f);
};

// SIMD128-accelerated neural network kernels
float silu_scalar(float x);
void silu_inplace(float* x, int n);
void linear_forward(const float* in, const LinearParams& p, float* out);
void group_norm_forward(const Tensor& in, const GroupNormParams& p, Tensor& out, bool apply_silu);
void group_norm_film_silu(const Tensor& in, const GroupNormParams& p,
                          const float* scale, const float* shift, Tensor& out);
void conv2d_forward(const Tensor& in, const Conv2dParams& p, Tensor& out);
void add_residual(Tensor& dst, const Tensor& src);
void upsample_nearest_2x(const Tensor& in, Tensor& out);
void concat_channels(const Tensor& a, const Tensor& b, Tensor& out);
void spatial_self_attention(const Tensor& in,
                            const GroupNormParams& norm,
                            const Conv2dParams& qkv_proj,
                            const Conv2dParams& out_proj,
                            int num_heads,
                            Tensor& out,
                            float* scratch);

} // namespace ddim
