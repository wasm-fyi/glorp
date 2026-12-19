#include "tensor.hpp"
#include <math.h>
#include <string.h>

namespace ddim {

float Rng::next_normal() {
    float u1 = next_uniform();
    float u2 = next_uniform();
    if (u1 < 1e-7f) u1 = 1e-7f;
    float r = sqrtf(-2.0f * logf(u1));
    float theta = 2.0f * static_cast<float>(M_PI) * u2;
    return r * cosf(theta);
}

static inline float* alloc_floats(size_t count) {
    float* p = static_cast<float*>(glorp_malloc(count * sizeof(float)));
    return p;
}

static inline float hsum_f32x4(v128_t v) {
    return wasm_f32x4_extract_lane(v, 0) +
           wasm_f32x4_extract_lane(v, 1) +
           wasm_f32x4_extract_lane(v, 2) +
           wasm_f32x4_extract_lane(v, 3);
}

Tensor Tensor::alloc(int c_, int h_, int w_) {
    Tensor t;
    t.c = c_;
    t.h = h_;
    t.w = w_;
    t.data = alloc_floats(static_cast<size_t>(c_) * static_cast<size_t>(h_) * static_cast<size_t>(w_));
    return t;
}

void Tensor::fill_zero() {
    memset(data, 0, static_cast<size_t>(numel()) * sizeof(float));
}

void Tensor::fill_normal(Rng& rng, float scale) {
    int n = numel();
    for (int i = 0; i < n; ++i) {
        data[i] = rng.next_normal() * scale;
    }
}

void Tensor::fill_const(float val) {
    int n = numel();
    v128_t vv = wasm_f32x4_splat(val);
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        wasm_v128_store(data + i, vv);
    }
    for (; i < n; ++i) data[i] = val;
}

void GroupNormParams::init(int ch, int num_groups, Rng& rng) {
    channels = ch;
    groups = num_groups;
    gamma = alloc_floats(static_cast<size_t>(ch));
    beta = alloc_floats(static_cast<size_t>(ch));
    for (int i = 0; i < ch; ++i) {
        gamma[i] = 1.0f + 0.04f * rng.next_normal();
        beta[i] = 0.02f * rng.next_normal();
    }
}

void Conv2dParams::init(int in_c_, int out_c_, int k_, int stride_, int pad_, Rng& rng, float gain) {
    in_c = in_c_;
    out_c = out_c_;
    k = k_;
    stride = stride_;
    pad = pad_;
    size_t wcount = static_cast<size_t>(out_c) * static_cast<size_t>(in_c) *
                    static_cast<size_t>(k) * static_cast<size_t>(k);
    weight = alloc_floats(wcount);
    bias = alloc_floats(static_cast<size_t>(out_c));

    float fan_in = static_cast<float>(in_c * k * k);
    float std = gain * sqrtf(1.0f / fan_in);
    for (size_t i = 0; i < wcount; ++i) {
        weight[i] = rng.next_normal() * std;
    }
    for (int i = 0; i < out_c; ++i) {
        bias[i] = 0.01f * rng.next_normal();
    }
}

void LinearParams::init(int in_d, int out_d, Rng& rng, float gain) {
    in_dim = in_d;
    out_dim = out_d;
    size_t wcount = static_cast<size_t>(out_d) * static_cast<size_t>(in_d);
    weight = alloc_floats(wcount);
    bias = alloc_floats(static_cast<size_t>(out_d));

    float std = gain * sqrtf(1.0f / static_cast<float>(in_d));
    for (size_t i = 0; i < wcount; ++i) {
        weight[i] = rng.next_normal() * std;
    }
    for (int i = 0; i < out_d; ++i) {
        bias[i] = 0.01f * rng.next_normal();
    }
}

float silu_scalar(float x) {
    // Clamp exponent argument for numerical safety
    float cx = -x;
    if (cx > 20.0f) return 0.0f;
    if (cx < -20.0f) return x;
    return x / (1.0f + expf(cx));
}

void silu_inplace(float* x, int n) {
    for (int i = 0; i < n; ++i) {
        x[i] = silu_scalar(x[i]);
    }
}

void linear_forward(const float* in, const LinearParams& p, float* out) {
    const int in_d = p.in_dim;
    const int out_d = p.out_dim;
    for (int o = 0; o < out_d; ++o) {
        const float* wrow = p.weight + o * in_d;
        v128_t acc = wasm_f32x4_splat(0.0f);
        int i = 0;
        for (; i + 4 <= in_d; i += 4) {
            v128_t vi = wasm_v128_load(in + i);
            v128_t vw = wasm_v128_load(wrow + i);
            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(vi, vw));
        }
        float sum = p.bias[o] + hsum_f32x4(acc);
        for (; i < in_d; ++i) {
            sum += in[i] * wrow[i];
        }
        out[o] = sum;
    }
}

void group_norm_forward(const Tensor& in, const GroupNormParams& p, Tensor& out, bool apply_silu) {
    const int C = in.c;
    const int HW = in.hw();
    const int G = p.groups;
    const int cpg = C / G;
    const int group_elems = cpg * HW;
    const float inv_n = 1.0f / static_cast<float>(group_elems);

    for (int g = 0; g < G; ++g) {
        const int c0 = g * cpg;
        const float* base = in.data + c0 * HW;

        // Mean via SIMD128
        v128_t vsum = wasm_f32x4_splat(0.0f);
        int i = 0;
        for (; i + 4 <= group_elems; i += 4) {
            vsum = wasm_f32x4_add(vsum, wasm_v128_load(base + i));
        }
        float mean = hsum_f32x4(vsum);
        for (; i < group_elems; ++i) mean += base[i];
        mean *= inv_n;

        // Variance via SIMD128
        v128_t vmean = wasm_f32x4_splat(mean);
        v128_t vvar = wasm_f32x4_splat(0.0f);
        i = 0;
        for (; i + 4 <= group_elems; i += 4) {
            v128_t d = wasm_f32x4_sub(wasm_v128_load(base + i), vmean);
            vvar = wasm_f32x4_add(vvar, wasm_f32x4_mul(d, d));
        }
        float var = hsum_f32x4(vvar);
        for (; i < group_elems; ++i) {
            float d = base[i] - mean;
            var += d * d;
        }
        float inv_std = 1.0f / sqrtf(var * inv_n + 1e-5f);

        // Normalize + affine + optional SiLU
        for (int lc = 0; lc < cpg; ++lc) {
            const int ch = c0 + lc;
            const float* src = in.data + ch * HW;
            float* dst = out.data + ch * HW;
            const float scale = p.gamma[ch] * inv_std;
            const float bias = p.beta[ch] - mean * scale;
            v128_t vsc = wasm_f32x4_splat(scale);
            v128_t vbi = wasm_f32x4_splat(bias);
            int j = 0;
            for (; j + 4 <= HW; j += 4) {
                v128_t y = wasm_f32x4_add(wasm_f32x4_mul(wasm_v128_load(src + j), vsc), vbi);
                wasm_v128_store(dst + j, y);
            }
            for (; j < HW; ++j) {
                dst[j] = src[j] * scale + bias;
            }
            if (apply_silu) {
                silu_inplace(dst, HW);
            }
        }
    }
}

void group_norm_film_silu(const Tensor& in, const GroupNormParams& p,
                          const float* film_scale, const float* film_shift, Tensor& out) {
    group_norm_forward(in, p, out, false);
    const int C = in.c;
    const int HW = in.hw();
    for (int ch = 0; ch < C; ++ch) {
        float* dst = out.data + ch * HW;
        const float sc = 1.0f + film_scale[ch];
        const float sh = film_shift[ch];
        v128_t vsc = wasm_f32x4_splat(sc);
        v128_t vsh = wasm_f32x4_splat(sh);
        int j = 0;
        for (; j + 4 <= HW; j += 4) {
            v128_t y = wasm_f32x4_add(wasm_f32x4_mul(wasm_v128_load(dst + j), vsc), vsh);
            wasm_v128_store(dst + j, y);
        }
        for (; j < HW; ++j) {
            dst[j] = dst[j] * sc + sh;
        }
        silu_inplace(dst, HW);
    }
}

void conv2d_forward(const Tensor& in, const Conv2dParams& p, Tensor& out) {
    const int in_c = in.c;
    const int in_h = in.h;
    const int in_w = in.w;
    const int out_c = p.out_c;
    const int out_h = out.h;
    const int out_w = out.w;
    const int out_hw = out_h * out_w;

    // Fast path 1: 1x1 pointwise convolution (SIMD128 over spatial HW)
    if (p.k == 1 && p.stride == 1 && p.pad == 0) {
        for (int oc = 0; oc < out_c; ++oc) {
            float* dst = out.data + oc * out_hw;
            v128_t vb = wasm_f32x4_splat(p.bias[oc]);
            int i = 0;
            for (; i + 4 <= out_hw; i += 4) wasm_v128_store(dst + i, vb);
            for (; i < out_hw; ++i) dst[i] = p.bias[oc];

            const float* wrow = p.weight + oc * in_c;
            for (int ic = 0; ic < in_c; ++ic) {
                const float* src = in.data + ic * out_hw;
                v128_t vw = wasm_f32x4_splat(wrow[ic]);
                int j = 0;
                for (; j + 4 <= out_hw; j += 4) {
                    v128_t acc = wasm_v128_load(dst + j);
                    v128_t x = wasm_v128_load(src + j);
                    wasm_v128_store(dst + j, wasm_f32x4_add(acc, wasm_f32x4_mul(x, vw)));
                }
                for (; j < out_hw; ++j) dst[j] += src[j] * wrow[ic];
            }
        }
        return;
    }

    // Fast path 2: 3x3 stride=1 pad=1 spatial convolution (SIMD128 over padded rows)
    if (p.k == 3 && p.stride == 1 && p.pad == 1) {
        float row_pad[64]; // in_w <= 16, plenty of margin
        for (int oc = 0; oc < out_c; ++oc) {
            float* dst = out.data + oc * out_hw;
            v128_t vb = wasm_f32x4_splat(p.bias[oc]);
            for (int i = 0; i < out_hw; i += 4) {
                wasm_v128_store(dst + i, vb);
            }
        }

        for (int ic = 0; ic < in_c; ++ic) {
            const float* in_plane = in.data + ic * (in_h * in_w);
            for (int iy = 0; iy < in_h; ++iy) {
                // Build zero-padded input row [0, row..., 0]
                row_pad[0] = 0.0f;
                memcpy(row_pad + 1, in_plane + iy * in_w, static_cast<size_t>(in_w) * sizeof(float));
                row_pad[in_w + 1] = 0.0f;

                // Contribute input row `iy` to output rows oy = iy - (ky - 1) for ky in {0, 1, 2}
                for (int ky = 0; ky < 3; ++ky) {
                    const int oy = iy - (ky - 1);
                    if (oy < 0 || oy >= out_h) continue;

                    for (int oc = 0; oc < out_c; ++oc) {
                        const float* w3 = p.weight + ((oc * in_c + ic) * 3 + ky) * 3;
                        const v128_t vw0 = wasm_f32x4_splat(w3[0]);
                        const v128_t vw1 = wasm_f32x4_splat(w3[1]);
                        const v128_t vw2 = wasm_f32x4_splat(w3[2]);
                        float* dst_row = out.data + oc * out_hw + oy * out_w;

                        for (int ox = 0; ox < out_w; ox += 4) {
                            v128_t acc = wasm_v128_load(dst_row + ox);
                            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row_pad + ox), vw0));
                            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row_pad + ox + 1), vw1));
                            acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(row_pad + ox + 2), vw2));
                            wasm_v128_store(dst_row + ox, acc);
                        }
                    }
                }
            }
        }
        return;
    }

    // General path (3x3 stride=2 pad=1 downsampling convolution)
    const int K = p.k;
    const int S = p.stride;
    const int P = p.pad;
    for (int oc = 0; oc < out_c; ++oc) {
        for (int oy = 0; oy < out_h; ++oy) {
            for (int ox = 0; ox < out_w; ++ox) {
                float sum = p.bias[oc];
                for (int ic = 0; ic < in_c; ++ic) {
                    const float* w_base = p.weight + (oc * in_c + ic) * K * K;
                    const float* in_plane = in.data + ic * (in_h * in_w);
                    for (int ky = 0; ky < K; ++ky) {
                        int iy = oy * S + ky - P;
                        if (iy < 0 || iy >= in_h) continue;
                        for (int kx = 0; kx < K; ++kx) {
                            int ix = ox * S + kx - P;
                            if (ix < 0 || ix >= in_w) continue;
                            sum += in_plane[iy * in_w + ix] * w_base[ky * K + kx];
                        }
                    }
                }
                out.data[oc * out_hw + oy * out_w + ox] = sum;
            }
        }
    }
}

void add_residual(Tensor& dst, const Tensor& src) {
    const int n = dst.numel();
    int i = 0;
    for (; i + 4 <= n; i += 4) {
        v128_t a = wasm_v128_load(dst.data + i);
        v128_t b = wasm_v128_load(src.data + i);
        wasm_v128_store(dst.data + i, wasm_f32x4_add(a, b));
    }
    for (; i < n; ++i) dst.data[i] += src.data[i];
}

void upsample_nearest_2x(const Tensor& in, Tensor& out) {
    const int C = in.c;
    const int ih = in.h;
    const int iw = in.w;
    const int oh = out.h;
    const int ow = out.w;

    for (int c = 0; c < C; ++c) {
        const float* src = in.data + c * (ih * iw);
        float* dst = out.data + c * (oh * ow);
        for (int y = 0; y < ih; ++y) {
            float* drow0 = dst + (2 * y) * ow;
            float* drow1 = dst + (2 * y + 1) * ow;
            const float* srow = src + y * iw;
            for (int x = 0; x < iw; ++x) {
                float v = srow[x];
                drow0[2 * x] = v;
                drow0[2 * x + 1] = v;
                drow1[2 * x] = v;
                drow1[2 * x + 1] = v;
            }
        }
    }
}

void concat_channels(const Tensor& a, const Tensor& b, Tensor& out) {
    const size_t bytes_a = static_cast<size_t>(a.numel()) * sizeof(float);
    const size_t bytes_b = static_cast<size_t>(b.numel()) * sizeof(float);
    memcpy(out.data, a.data, bytes_a);
    memcpy(out.data + a.numel(), b.data, bytes_b);
}

void spatial_self_attention(const Tensor& in,
                            const GroupNormParams& norm,
                            const Conv2dParams& qkv_proj,
                            const Conv2dParams& out_proj,
                            int num_heads,
                            Tensor& out,
                            float* scratch) {
    const int C = in.c;
    const int H = in.h;
    const int W = in.w;
    const int N = H * W; // spatial sequence length (64 or 16)
    const int head_dim = C / num_heads;
    const float inv_sqrt_d = 1.0f / sqrtf(static_cast<float>(head_dim));

    // Partition scratch buffer: norm_buf [C*N], qkv [3*C*N], attn_out [C*N], scores [N]
    Tensor norm_t{scratch, C, H, W};
    Tensor qkv_t{scratch + C * N, 3 * C, H, W};
    Tensor ctx_t{scratch + 4 * C * N, C, H, W};
    float* scores = scratch + 5 * C * N;

    // 1. Pre-norm + QKV 1x1 projection
    group_norm_forward(in, norm, norm_t, false);
    conv2d_forward(norm_t, qkv_proj, qkv_t);

    const float* Q = qkv_t.data;
    const float* K = qkv_t.data + C * N;
    const float* V = qkv_t.data + 2 * C * N;

    ctx_t.fill_zero();

    // 2. Multi-head scaled dot-product attention over N spatial tokens
    for (int head = 0; head < num_heads; ++head) {
        const int c_off = head * head_dim;

        for (int qi = 0; qi < N; ++qi) {
            float max_s = -1e30f;
            for (int ki = 0; ki < N; ++ki) {
                float dot = 0.0f;
                for (int d = 0; d < head_dim; ++d) {
                    dot += Q[(c_off + d) * N + qi] * K[(c_off + d) * N + ki];
                }
                float s = dot * inv_sqrt_d;
                scores[ki] = s;
                if (s > max_s) max_s = s;
            }

            // Numerically stable softmax
            float sum_exp = 0.0f;
            for (int ki = 0; ki < N; ++ki) {
                float e = expf(scores[ki] - max_s);
                scores[ki] = e;
                sum_exp += e;
            }
            float inv_sum = 1.0f / sum_exp;
            v128_t v_inv = wasm_f32x4_splat(inv_sum);
            for (int ki = 0; ki < N; ki += 4) {
                wasm_v128_store(scores + ki, wasm_f32x4_mul(wasm_v128_load(scores + ki), v_inv));
            }

            // Weighted value aggregation: ctx[c_off+d, qi] = sum_ki scores[ki] * V[c_off+d, ki]
            for (int d = 0; d < head_dim; ++d) {
                const float* vrow = V + (c_off + d) * N;
                v128_t acc = wasm_f32x4_splat(0.0f);
                for (int ki = 0; ki < N; ki += 4) {
                    acc = wasm_f32x4_add(acc, wasm_f32x4_mul(wasm_v128_load(scores + ki), wasm_v128_load(vrow + ki)));
                }
                ctx_t.data[(c_off + d) * N + qi] = hsum_f32x4(acc);
            }
        }
    }

    // 3. Output 1x1 projection + residual skip from input
    conv2d_forward(ctx_t, out_proj, out);
    add_residual(out, in);
}

} // namespace ddim
