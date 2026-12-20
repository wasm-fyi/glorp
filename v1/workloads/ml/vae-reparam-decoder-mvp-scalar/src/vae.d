module vae;

import core.simd;
import math_simd;

@nogc nothrow:

enum size_t LATENT_DIM = 64;
enum size_t PATCH_H = 32;
enum size_t PATCH_W = 32;
enum size_t PATCH_C = 3;

struct VaeModel {
    // Lightweight encoder projection from 3x8x8 pooled patch -> mu[64], logvar[64]
    align(16) float[LATENT_DIM * 192] enc_w_mu;
    align(16) float[LATENT_DIM * 192] enc_w_lv;
    align(16) float[LATENT_DIM] enc_b_mu;
    align(16) float[LATENT_DIM] enc_b_lv;

    // Decoder FC: 64 -> 64 * 4 * 4 (1024)
    align(16) float[1024 * LATENT_DIM] dec_fc_w;
    align(16) float[1024] dec_fc_b;

    // UpConv1: ConvTranspose2d(64 -> 32, k=4, stride=2, pad=1): 4x4 -> 8x8
    align(16) float[64 * 32 * 16] up1_w;
    align(16) float[32] up1_b;
    align(16) float[32] gn1_gamma;
    align(16) float[32] gn1_beta;

    // UpConv2: ConvTranspose2d(32 -> 16, k=4, stride=2, pad=1): 8x8 -> 16x16
    align(16) float[32 * 16 * 16] up2_w;
    align(16) float[16] up2_b;
    align(16) float[16] gn2_gamma;
    align(16) float[16] gn2_beta;

    // UpConv3: ConvTranspose2d(16 -> 3, k=4, stride=2, pad=1): 16x16 -> 32x32
    align(16) float[16 * 3 * 16] up3_w;
    align(16) float[3] up3_b;
}

struct VaeBuffers {
    align(16) float[PATCH_C * PATCH_H * PATCH_W] target_patch;
    align(16) float[192] enc_pooled;
    align(16) float[LATENT_DIM] mu;
    align(16) float[LATENT_DIM] logvar;
    align(16) float[LATENT_DIM] eps;
    align(16) float[LATENT_DIM] z;
    align(16) float[64 * 4 * 4] feat4;
    align(16) float[32 * 8 * 8] feat8;
    align(16) float[16 * 16 * 16] feat16;
    align(16) float[PATCH_C * PATCH_H * PATCH_W] recon_patch;
}

struct VaeMetrics {
    float kl_loss;
    float mse_loss;
    float elbo;
}

private void fillWeights(float* dst, size_t n, float scale, ulong* rng) {
    for (size_t i = 0; i < n; i++) {
        dst[i] = (splitmixUnit(rng) * 2.0f - 1.0f) * scale;
    }
}

void initModel(VaeModel* m, ulong seed) {
    ulong rng = seed;
    fillWeights(m.enc_w_mu.ptr, LATENT_DIM * 192, 0.08f, &rng);
    fillWeights(m.enc_w_lv.ptr, LATENT_DIM * 192, 0.06f, &rng);
    fillWeights(m.enc_b_mu.ptr, LATENT_DIM, 0.05f, &rng);
    for (size_t i = 0; i < LATENT_DIM; i++) {
        m.enc_b_lv[i] = -0.6f + 0.1f * (splitmixUnit(&rng) * 2.0f - 1.0f);
    }

    fillWeights(m.dec_fc_w.ptr, 1024 * LATENT_DIM, 0.125f, &rng);
    fillWeights(m.dec_fc_b.ptr, 1024, 0.02f, &rng);

    fillWeights(m.up1_w.ptr, 64 * 32 * 16, 0.045f, &rng);
    fillWeights(m.up1_b.ptr, 32, 0.02f, &rng);
    for (size_t i = 0; i < 32; i++) {
        m.gn1_gamma[i] = 1.0f + 0.05f * (splitmixUnit(&rng) * 2.0f - 1.0f);
        m.gn1_beta[i] = 0.02f * (splitmixUnit(&rng) * 2.0f - 1.0f);
    }

    fillWeights(m.up2_w.ptr, 32 * 16 * 16, 0.065f, &rng);
    fillWeights(m.up2_b.ptr, 16, 0.02f, &rng);
    for (size_t i = 0; i < 16; i++) {
        m.gn2_gamma[i] = 1.0f + 0.05f * (splitmixUnit(&rng) * 2.0f - 1.0f);
        m.gn2_beta[i] = 0.02f * (splitmixUnit(&rng) * 2.0f - 1.0f);
    }

    fillWeights(m.up3_w.ptr, 16 * 3 * 16, 0.09f, &rng);
    fillWeights(m.up3_b.ptr, 3, 0.01f, &rng);
}

void encodePatch(const(VaeModel)* m, VaeBuffers* buf) {
    // 4x4 average pool of 3x32x32 target patch -> 3x8x8 = 192 features
    for (size_t c = 0; c < PATCH_C; c++) {
        const(float)* plane = buf.target_patch.ptr + c * (PATCH_H * PATCH_W);
        for (size_t py = 0; py < 8; py++) {
            for (size_t px = 0; px < 8; px++) {
                float sum = 0.0f;
                for (size_t dy = 0; dy < 4; dy++) {
                    size_t row = (py * 4 + dy) * PATCH_W + px * 4;
                    float4 v = *cast(const(float4)*)(plane + row);
                    sum += v[0] + v[1] + v[2] + v[3];
                }
                buf.enc_pooled[c * 64 + py * 8 + px] = sum * (1.0f / 16.0f);
            }
        }
    }

    // Project 192 -> mu[64], logvar[64] with SIMD128
    for (size_t j = 0; j < LATENT_DIM; j++) {
        const(float)* w_mu = m.enc_w_mu.ptr + j * 192;
        const(float)* w_lv = m.enc_w_lv.ptr + j * 192;
        float4 acc_mu = splat4(0.0f);
        float4 acc_lv = splat4(0.0f);
        for (size_t k = 0; k < 192; k += 4) {
            float4 vx = *cast(const(float4)*)(buf.enc_pooled.ptr + k);
            acc_mu += vx * (*cast(const(float4)*)(w_mu + k));
            acc_lv += vx * (*cast(const(float4)*)(w_lv + k));
        }
        buf.mu[j] = m.enc_b_mu[j] + acc_mu[0] + acc_mu[1] + acc_mu[2] + acc_mu[3];
        float lv = m.enc_b_lv[j] + acc_lv[0] + acc_lv[1] + acc_lv[2] + acc_lv[3];
        if (lv > 4.0f) lv = 4.0f;
        if (lv < -6.0f) lv = -6.0f;
        buf.logvar[j] = lv;
    }
}

float reparameterize(VaeBuffers* buf, ulong* rng) {
    for (size_t i = 0; i < LATENT_DIM; i += 2) {
        float z0, z1;
        boxMullerPair(rng, &z0, &z1);
        buf.eps[i] = z0;
        buf.eps[i + 1] = z1;
    }

    float kl_sum = 0.0f;
    for (size_t i = 0; i < LATENT_DIM; i += 4) {
        float4 vmu = *cast(const(float4)*)(buf.mu.ptr + i);
        float4 vlv = *cast(const(float4)*)(buf.logvar.ptr + i);
        float4 veps = *cast(const(float4)*)(buf.eps.ptr + i);

        float4 vsig = void;
        float4 vexp_lv = void;
        foreach (lane; 0 .. 4) {
            vsig[lane] = expfPure(0.5f * vlv[lane]);
            vexp_lv[lane] = expfPure(vlv[lane]);
        }

        float4 vz = vmu + vsig * veps;
        *cast(float4*)(buf.z.ptr + i) = vz;

        float4 vkl = splat4(1.0f) + vlv - (vmu * vmu) - vexp_lv;
        kl_sum += vkl[0] + vkl[1] + vkl[2] + vkl[3];
    }
    return -0.5f * kl_sum;
}

/// Strided ConvTranspose2d (stride=2, kernel=4x4, padding=1): H_out = 2*H_in, W_out = 2*W_in.
/// Weight layout: [in_c][out_c][4][4].
private void convTranspose2x2(
    const(float)* src,
    float* dst,
    const(float)* w,
    const(float)* bias,
    size_t in_c,
    size_t out_c,
    size_t in_h,
    size_t in_w
) {
    const size_t out_h = in_h * 2;
    const size_t out_w = in_w * 2;
    const size_t in_hw = in_h * in_w;
    const size_t out_hw = out_h * out_w;

    for (size_t oc = 0; oc < out_c; oc++) {
        float4 vb = splat4(bias[oc]);
        float* out_plane = dst + oc * out_hw;
        for (size_t i = 0; i < out_hw; i += 4) {
            *cast(float4*)(out_plane + i) = vb;
        }
    }

    for (size_t ic = 0; ic < in_c; ic++) {
        const(float)* in_plane = src + ic * in_hw;
        for (size_t oc = 0; oc < out_c; oc++) {
            const(float)* w_ker = w + (ic * out_c + oc) * 16;
            float* out_plane = dst + oc * out_hw;

            for (size_t iy = 0; iy < in_h; iy++) {
                for (size_t ix = 0; ix < in_w; ix++) {
                    float val = in_plane[iy * in_w + ix];
                    float4 vval = splat4(val);
                    size_t base_oy = iy * 2; // with pad=1: oy = iy*2 + ky - 1
                    size_t base_ox = ix * 2;

                    for (size_t ky = 0; ky < 4; ky++) {
                        int oy = cast(int)(base_oy + ky) - 1;
                        if (oy < 0 || oy >= cast(int)out_h) continue;
                        float* out_row = out_plane + cast(size_t)oy * out_w;

                        // 4 horizontal kernel taps [0..4]
                        float4 vw = *cast(const(float4)*)(w_ker + ky * 4);
                        float4 contrib = vval * vw;
                        for (size_t kx = 0; kx < 4; kx++) {
                            int ox = cast(int)(base_ox + kx) - 1;
                            if (ox >= 0 && ox < cast(int)out_w) {
                                out_row[cast(size_t)ox] += contrib[kx];
                            }
                        }
                    }
                }
            }
        }
    }
}

private void groupNormSiLU(
    float* data,
    const(float)* gamma,
    const(float)* beta,
    size_t c,
    size_t hw,
    size_t groups
) {
    const size_t ch_per_g = c / groups;
    const size_t g_elems = ch_per_g * hw;
    const float inv_n = 1.0f / cast(float)g_elems;

    for (size_t g = 0; g < groups; g++) {
        size_t ch0 = g * ch_per_g;
        float* base = data + ch0 * hw;

        float4 vsum = splat4(0.0f);
        for (size_t i = 0; i < g_elems; i += 4) {
            vsum += *cast(const(float4)*)(base + i);
        }
        float mean = (vsum[0] + vsum[1] + vsum[2] + vsum[3]) * inv_n;
        float4 vmean = splat4(mean);

        float4 vvar = splat4(0.0f);
        for (size_t i = 0; i < g_elems; i += 4) {
            float4 d = *cast(const(float4)*)(base + i) - vmean;
            vvar += d * d;
        }
        float variance = (vvar[0] + vvar[1] + vvar[2] + vvar[3]) * inv_n;
        float inv_std = 1.0f / sqrtfPure(variance + 1e-5f);

        for (size_t ch = ch0; ch < ch0 + ch_per_g; ch++) {
            float scale = gamma[ch] * inv_std;
            float shift = beta[ch] - mean * scale;
            float* plane = data + ch * hw;
            for (size_t i = 0; i < hw; i++) {
                plane[i] = silufPure(plane[i] * scale + shift);
            }
        }
    }
}

VaeMetrics decodeAndMeasure(const(VaeModel)* m, VaeBuffers* buf, ulong* rng) {
    float kl = reparameterize(buf, rng);

    // 1. FC latent projection: 64 -> 1024 ([64, 4, 4]) + SiLU
    for (size_t j = 0; j < 1024; j++) {
        const(float)* row = m.dec_fc_w.ptr + j * LATENT_DIM;
        float4 acc = splat4(0.0f);
        for (size_t k = 0; k < LATENT_DIM; k += 4) {
            acc += (*cast(const(float4)*)(buf.z.ptr + k)) * (*cast(const(float4)*)(row + k));
        }
        float v = m.dec_fc_b[j] + acc[0] + acc[1] + acc[2] + acc[3];
        buf.feat4[j] = silufPure(v);
    }

    // 2. Deconv block 1: [64, 4, 4] -> [32, 8, 8] + GroupNorm + SiLU
    convTranspose2x2(buf.feat4.ptr, buf.feat8.ptr, m.up1_w.ptr, m.up1_b.ptr, 64, 32, 4, 4);
    groupNormSiLU(buf.feat8.ptr, m.gn1_gamma.ptr, m.gn1_beta.ptr, 32, 8 * 8, 4);

    // 3. Deconv block 2: [32, 8, 8] -> [16, 16, 16] + GroupNorm + SiLU
    convTranspose2x2(buf.feat8.ptr, buf.feat16.ptr, m.up2_w.ptr, m.up2_b.ptr, 32, 16, 8, 8);
    groupNormSiLU(buf.feat16.ptr, m.gn2_gamma.ptr, m.gn2_beta.ptr, 16, 16 * 16, 4);

    // 4. Deconv block 3: [16, 16, 16] -> [3, 32, 32] + Tanh RGB output
    convTranspose2x2(buf.feat16.ptr, buf.recon_patch.ptr, m.up3_w.ptr, m.up3_b.ptr, 16, 3, 16, 16);

    const size_t total = PATCH_C * PATCH_H * PATCH_W;
    float4 vmse = splat4(0.0f);
    for (size_t i = 0; i < total; i += 4) {
        float4 r = void;
        foreach (lane; 0 .. 4) {
            r[lane] = tanhfPure(buf.recon_patch[i + lane]);
        }
        *cast(float4*)(buf.recon_patch.ptr + i) = r;
        float4 tgt = *cast(const(float4)*)(buf.target_patch.ptr + i);
        float4 diff = r - tgt;
        vmse += diff * diff;
    }
    float mse = (vmse[0] + vmse[1] + vmse[2] + vmse[3]) / cast(float)total;

    VaeMetrics res = { kl, mse, mse + 0.01f * kl };
    return res;
}
