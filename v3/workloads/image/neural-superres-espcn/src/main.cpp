#include "espcn.hpp"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#include "xxhash.h"

void* operator new(size_t sz) { return glorp_malloc(sz); }
void* operator new[](size_t sz) { return glorp_malloc(sz); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace {

static void synthesize_hr_and_lr(float* hr, float* lr) {
    /* 192x192 rich high-frequency HR ground-truth scene */
    for (int y = 0; y < espcn::kHrH; ++y) {
        float fy = static_cast<float>(y) / static_cast<float>(espcn::kHrH);
        for (int x = 0; x < espcn::kHrW; ++x) {
            float fx = static_cast<float>(x) / static_cast<float>(espcn::kHrW);

            /* Concentric chirp rings + crisp diagonal gratings + Perlin micro-texture */
            float dx = fx - 0.5f;
            float dy = fy - 0.5f;
            float r = sqrtf(dx * dx + dy * dy);
            float chirp = 0.5f + 0.5f * cosf(95.0f * r * r);
            float bars = (sinf(fx * 52.0f + fy * 31.0f) > 0.0f) ? 0.85f : 0.15f;
            float tex = 0.5f + 0.4f * stb_perlin_fbm_noise3(fx * 10.0f, fy * 10.0f, 0.6f, 2.0f, 0.5f, 3);

            float val;
            if (x < espcn::kHrW / 2 && y < espcn::kHrH / 2) {
                val = 0.65f * chirp + 0.35f * tex;
            } else if (x >= espcn::kHrW / 2 && y < espcn::kHrH / 2) {
                val = 0.75f * bars + 0.25f * tex;
            } else {
                val = tex;
            }
            if (val < 0.0f) val = 0.0f;
            if (val > 1.0f) val = 1.0f;
            hr[y * espcn::kHrW + x] = val;
        }
    }

    /* 3x3 box-Gaussian anti-aliased downsample to 64x64 LR */
    for (int ly = 0; ly < espcn::kLrH; ++ly) {
        for (int lx = 0; lx < espcn::kLrW; ++lx) {
            float sum = 0.0f;
            for (int dy = 0; dy < 3; ++dy) {
                for (int dx = 0; dx < 3; ++dx) {
                    sum += hr[(ly * 3 + dy) * espcn::kHrW + (lx * 3 + dx)];
                }
            }
            lr[ly * espcn::kLrW + lx] = sum / 9.0f;
        }
    }
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    espcn_exn_reset();

    /* Exercise Wasm 3.0 try_table / throw / throw_ref exception handling guards */
    int32_t rc_bad1 = espcn_exn_guard(0, espcn::kLrH, espcn::kScale, 0);
    int32_t rc_bad2 = espcn_exn_guard(espcn::kLrW, espcn::kLrH, 2, 0);
    int32_t rc_bad3 = espcn_exn_guard(espcn::kLrW, espcn::kLrH, espcn::kScale, -7);
    int32_t rc_ok   = espcn_exn_guard(espcn::kLrW, espcn::kLrH, espcn::kScale, 1024);
    if (rc_bad1 != -1 || rc_bad2 != -2 || rc_bad3 != -3 || rc_ok != 0) {
        return 0xDEAD0003ULL;
    }

    const int hr_n = espcn::kHrW * espcn::kHrH;
    const int lr_n = espcn::kLrW * espcn::kLrH;

    float* hr_gt = static_cast<float*>(glorp_malloc(hr_n * sizeof(float)));
    float* lr_y  = static_cast<float*>(glorp_malloc(lr_n * sizeof(float)));
    float* hr_bicubic = static_cast<float*>(glorp_malloc(hr_n * sizeof(float)));
    float* hr_espcn   = static_cast<float*>(glorp_malloc(hr_n * sizeof(float)));

    synthesize_hr_and_lr(hr_gt, lr_y);

    espcn::EspcnModel* model = new espcn::EspcnModel();
    espcn::init_espcn_weights(*model);

    espcn::bicubic_upsample_3x(lr_y, espcn::kLrW, espcn::kLrH, hr_bicubic);

    espcn::TensorU8 feat1_q;
    float act1_scale = 1.0f;
    espcn::run_conv1_f32_to_u8q(lr_y, espcn::kLrW, espcn::kLrH, *model, feat1_q, act1_scale);

    espcn::TensorF32 feat2;
    espcn::run_conv2_relaxed_i8(feat1_q, act1_scale, *model, feat2);

    espcn::TensorF32 feat3;
    espcn::run_conv3_relaxed_f32(feat2, *model, feat3);

    espcn::subpixel_shuffle_3x_add_skip(feat3, hr_bicubic, hr_espcn, espcn::kLrW, espcn::kLrH);

    double psnr_bic = espcn::compute_psnr(hr_gt, hr_bicubic, hr_n);
    double psnr_sr  = espcn::compute_psnr(hr_gt, hr_espcn, hr_n);

    /* Validate the convnet output against bicubic baseline (sanity bounds) */
    if (!(psnr_sr > 15.0 && psnr_bic > 15.0)) {
        return 0xDEAD0004ULL;
    }

    uint8_t* hr_u8 = static_cast<uint8_t*>(glorp_malloc(hr_n));
    for (int i = 0; i < hr_n; ++i) {
        int v = static_cast<int>(hr_espcn[i] * 255.0f + 0.5f);
        if (v < 0) v = 0;
        if (v > 255) v = 255;
        hr_u8[i] = static_cast<uint8_t>(v);
    }

    uint64_t img_h = XXH64(hr_u8, hr_n, 0xE59C930000000001ULL);
    uint64_t summary[4];
    summary[0] = img_h;
    summary[1] = static_cast<uint64_t>(psnr_bic * 10000.0);
    summary[2] = static_cast<uint64_t>(psnr_sr * 10000.0);
    summary[3] = static_cast<uint32_t>(espcn_exn_digest());

    return XXH64(summary, sizeof(summary), 0x3F3F3F3F11223344ULL);
}
