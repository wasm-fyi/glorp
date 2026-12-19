#include "jxl_types.hpp"
#include "xyb_color.hpp"
#include "gaborish.hpp"
#include "adaptive_quant.hpp"
#include "vardct_transform.hpp"
#include "cfl_quant_entropy.hpp"

#define STB_PERLIN_IMPLEMENTATION
#include "stb_perlin.h"

#define QOI_NO_STDIO
#define QOI_MALLOC(sz) glorp_malloc(sz)
#define QOI_FREE(p) glorp_free(p)
#define QOI_IMPLEMENTATION
#include "qoi.h"

// Freestanding C++ heap operators backed by resettable glorp_shim arena
void* operator new(size_t sz) { return glorp_malloc(sz); }
void* operator new[](size_t sz) { return glorp_malloc(sz); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace {

// Synthesizes a rich 256x256 RGB photographic scene combining:
//  - Smooth sky gradient (triggers 32x32 DCT blocks)
//  - Anisotropic horizontal/vertical stripes & architecture (triggers 16x8 / 8x16 DCT blocks)
//  - Multi-octave Perlin mountain/foliage terrain (triggers 16x16 & 8x8 DCT blocks)
//  - Crisp circular emblem & checkerboard calibration target (triggers 8x8 & strong CfL)
void generate_test_image(uint8_t* rgb, int w, int h) {
    for (int y = 0; y < h; ++y) {
        float fy = static_cast<float>(y) / static_cast<float>(h);
        for (int x = 0; x < w; ++x) {
            float fx = static_cast<float>(x) / static_cast<float>(w);

            float r, g, b;
            if (y < 96) {
                // Smooth sky with subtle warm horizon & soft clouds
                float cloud = stb_perlin_fbm_noise3(fx * 3.5f, fy * 3.5f, 0.25f, 2.0f, 0.5f, 3);
                float t = fy / (96.0f / 256.0f);
                r = 0.22f + 0.58f * t + 0.08f * cloud;
                g = 0.42f + 0.40f * t + 0.08f * cloud;
                b = 0.85f - 0.20f * t + 0.05f * cloud;
            } else if (y < 168 && x < 128) {
                // Horizontal architectural slats (anisotropic -> 16x8 VarDCT)
                float stripe = sinf(static_cast<float>(y) * 0.65f) * 0.28f;
                float grain = stb_perlin_noise3(fx * 6.0f, fy * 6.0f, 1.3f, 0, 0, 0) * 0.06f;
                r = 0.56f + stripe + grain;
                g = 0.48f + stripe * 0.85f + grain;
                b = 0.38f + stripe * 0.65f + grain;
            } else if (y < 168 && x >= 128) {
                // Vertical ribbed glass facade (anisotropic -> 8x16 VarDCT)
                float stripe = cosf(static_cast<float>(x) * 0.62f) * 0.26f;
                float grain = stb_perlin_noise3(fx * 5.0f, fy * 5.0f, 2.7f, 0, 0, 0) * 0.05f;
                r = 0.34f + stripe * 0.60f + grain;
                g = 0.52f + stripe * 0.88f + grain;
                b = 0.64f + stripe + grain;
            } else {
                // Rich multi-octave Perlin landscape foliage & rocks
                float n1 = stb_perlin_fbm_noise3(fx * 14.0f, fy * 14.0f, 3.1f, 2.05f, 0.52f, 4);
                float n2 = stb_perlin_ridge_noise3(fx * 9.0f, fy * 9.0f, 0.7f, 2.0f, 0.5f, 1.0f, 3);
                r = 0.24f + 0.32f * n2 + 0.18f * n1;
                g = 0.38f + 0.28f * n1 + 0.22f * n2;
                b = 0.16f + 0.15f * n2 - 0.08f * n1;
            }

            // Sharp high-contrast circular sun/emblem in upper right
            float dx = static_cast<float>(x - 196);
            float dy = static_cast<float>(y - 46);
            float d2 = dx * dx + dy * dy;
            if (d2 < 24.0f * 24.0f) {
                float ring = (d2 > 18.0f * 18.0f) ? 0.15f : 0.96f;
                r = ring;
                g = ring * 0.86f;
                b = ring * 0.32f;
            }

            // Fine 4x4 checkerboard patch in bottom-right corner
            if (x >= 192 && x < 240 && y >= 192 && y < 240) {
                bool chk = (((x >> 2) ^ (y >> 2)) & 1) != 0;
                r = chk ? 0.92f : 0.12f;
                g = chk ? 0.88f : 0.16f;
                b = chk ? 0.82f : 0.22f;
            }

            int idx = (y * w + x) * 3;
            rgb[idx + 0] = static_cast<uint8_t>(jxl::clampi(static_cast<int>(jxl::clampf(r, 0.0f, 1.0f) * 255.0f + 0.5f), 0, 255));
            rgb[idx + 1] = static_cast<uint8_t>(jxl::clampi(static_cast<int>(jxl::clampf(g, 0.0f, 1.0f) * 255.0f + 0.5f), 0, 255));
            rgb[idx + 2] = static_cast<uint8_t>(jxl::clampi(static_cast<int>(jxl::clampf(b, 0.0f, 1.0f) * 255.0f + 0.5f), 0, 255));
        }
    }
}

uint64_t run_jxl_pass(const uint8_t* rgb_in, const jxl::DctTables& dct_tbl, float distance, uint8_t* rgb_out) {
    using namespace jxl;

    Image3F xyb_orig, xyb_sharp, coeff_planes, lf_planes, xyb_idct, xyb_gabor, xyb_epf;
    xyb_orig.alloc(kWidth, kHeight);
    xyb_sharp.alloc(kWidth, kHeight);
    coeff_planes.alloc(kWidth, kHeight);
    lf_planes.alloc(kBlocksX, kBlocksY);
    xyb_idct.alloc(kWidth, kHeight);
    xyb_gabor.alloc(kWidth, kHeight);
    xyb_epf.alloc(kWidth, kHeight);

    Plane<float> quant_field;
    quant_field.alloc(kBlocksX, kBlocksY);

    AcStrategyGrid grid;
    grid.alloc(kBlocksX, kBlocksY);

    // 1. sRGB -> XYB color transform
    srgb_to_xyb(rgb_in, xyb_orig);

    // 2. Encoder inverse-Gaborish pre-sharpening
    gaborish_inverse(xyb_orig, xyb_sharp);

    // 3. Adaptive quantization field & VarDCT 8x8..32x32 block strategy selection
    compute_adaptive_quant_field(xyb_orig, distance, quant_field);
    select_ac_strategies(xyb_orig, quant_field, grid);

    // 4. Forward VarDCT (8x8, 16x8, 8x16, 16x16, 32x32) + LF extraction
    forward_vardct_image(dct_tbl, xyb_sharp, grid, coeff_planes, lf_planes);

    // 5. LF gradient-predictor encode/decode
    EncodeStats stats;
    stats.lf_hash = encode_decode_lf_planes(lf_planes, distance);

    // 6. Chroma-from-Luma (CfL) estimation & forward prediction
    CflMap cfl;
    estimate_cfl_map(coeff_planes, cfl);
    apply_cfl_prediction(coeff_planes, cfl, /*inverse=*/false);

    uint64_t cfl_h = glorp_fnv1a64_init();
    cfl_h = glorp_fnv1a64_bytes(cfl_h, cfl.ytox, sizeof(cfl.ytox));
    cfl_h = glorp_fnv1a64_bytes(cfl_h, cfl.ytob, sizeof(cfl.ytob));
    stats.cfl_hash = cfl_h;

    // 7. Adaptive psychovisual AC quantization, tokenization, entropy estimation & dequantization
    quantize_tokenize_dequantize_ac(coeff_planes, grid, quant_field, distance, stats);

    // 8. Inverse CfL + Inverse VarDCT
    apply_cfl_prediction(coeff_planes, cfl, /*inverse=*/true);
    inverse_vardct_image(dct_tbl, coeff_planes, lf_planes, grid, xyb_idct);

    // 9. Decoder Gaborish reconstruction + EPF deblocking filter
    gaborish_forward(xyb_idct, xyb_gabor);
    apply_epf_filter(xyb_gabor, quant_field, distance, xyb_epf);

    // 10. XYB -> sRGB output
    xyb_to_srgb(xyb_epf, rgb_out);

    // Compute reconstruction MSE + fold all pipeline artifacts into deterministic checksum
    uint64_t mse_sum = 0;
    const int total_bytes = kWidth * kHeight * 3;
    for (int i = 0; i < total_bytes; ++i) {
        int diff = static_cast<int>(rgb_out[i]) - static_cast<int>(rgb_in[i]);
        mse_sum += static_cast<uint64_t>(diff * diff);
    }
    stats.mse_sum_q = mse_sum;

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, stats.count_8x8);
    h = glorp_fnv1a64_u64(h, stats.count_16x8);
    h = glorp_fnv1a64_u64(h, stats.count_8x16);
    h = glorp_fnv1a64_u64(h, stats.count_16x16);
    h = glorp_fnv1a64_u64(h, stats.count_32x32);
    h = glorp_fnv1a64_u64(h, stats.nonzero_ac);
    h = glorp_fnv1a64_u64(h, stats.total_tokens);
    h = glorp_fnv1a64_u64(h, stats.estimated_bits);
    h = glorp_fnv1a64_u64(h, stats.lf_hash);
    h = glorp_fnv1a64_u64(h, stats.ac_hash);
    h = glorp_fnv1a64_u64(h, stats.cfl_hash);
    h = glorp_fnv1a64_u64(h, stats.mse_sum_q);
    h = glorp_fnv1a64_bytes(h, rgb_out, static_cast<size_t>(total_bytes));
    return h;
}

} // namespace

extern "C" __attribute__((visibility("default")))
uint64_t benchmark(void) {
    glorp_heap_reset();

    const size_t img_bytes = static_cast<size_t>(jxl::kWidth) * static_cast<size_t>(jxl::kHeight) * 3u;
    uint8_t* rgb_src = static_cast<uint8_t*>(glorp_malloc(img_bytes));
    uint8_t* rgb_rec = static_cast<uint8_t*>(glorp_malloc(img_bytes));

    generate_test_image(rgb_src, jxl::kWidth, jxl::kHeight);

    jxl::DctTables dct_tbl;
    dct_tbl.init();

    // Run full VarDCT lossy pipeline at two butteraugli distances (high quality 1.0 and medium 2.2)
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, run_jxl_pass(rgb_src, dct_tbl, 1.0f, rgb_rec));
    h = glorp_fnv1a64_u64(h, run_jxl_pass(rgb_src, dct_tbl, 2.2f, rgb_rec));

    // Frame the final reconstructed RGB image using vendored QOI codec & verify lossless round-trip
    qoi_desc desc = {
        static_cast<unsigned int>(jxl::kWidth),
        static_cast<unsigned int>(jxl::kHeight),
        3,
        QOI_SRGB
    };
    int qoi_len = 0;
    void* qoi_buf = qoi_encode(rgb_rec, &desc, &qoi_len);
    if (qoi_buf && qoi_len > 0) {
        h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(qoi_len));
        h = glorp_fnv1a64_bytes(h, qoi_buf, static_cast<size_t>(qoi_len));
        qoi_desc dec_desc;
        void* decoded = qoi_decode(qoi_buf, qoi_len, &dec_desc, 3);
        if (decoded) {
            int eq = memcmp(decoded, rgb_rec, img_bytes) == 0 ? 1 : 0;
            h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(eq));
            glorp_free(decoded);
        }
        glorp_free(qoi_buf);
    }

    return h;
}
