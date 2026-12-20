#include "lut3d.hpp"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

static inline float clampf_01(float x) {
    return x < 0.0f ? 0.0f : (x > 1.0f ? 1.0f : x);
}

static inline float film_s_curve(float x, float contrast, float pivot) {
    // Rational S-curve preserving black=0, white=1
    x = clampf_01(x);
    float a = x / (pivot + 1e-6f);
    float b = (1.0f - x) / (1.0f - pivot + 1e-6f);
    float pa = powf(a, contrast);
    float pb = powf(b, contrast);
    float num = pa * pivot;
    float den = num + pb * (1.0f - pivot);
    return den > 0.0f ? num / den : x;
}

void build_film_emulation_lut(Lut3D &lut) {
    const float inv_n = 1.0f / static_cast<float>(LUT_DIM - 1);

    // Print film emulation 3x3 crosstalk matrix
    static constexpr float M[3][3] = {
        { 1.06f, -0.04f, -0.02f },
        {-0.03f,  1.05f, -0.02f },
        {-0.02f, -0.05f,  1.07f }
    };

    for (int b = 0; b < LUT_DIM; ++b) {
        float fb = static_cast<float>(b) * inv_n;
        for (int g = 0; g < LUT_DIM; ++g) {
            float fg = static_cast<float>(g) * inv_n;
            for (int r = 0; r < LUT_DIM; ++r) {
                float fr = static_cast<float>(r) * inv_n;

                // 1. Decode sRGB-like gamma -> linear light
                float lr = powf(fr, 2.2f);
                float lg = powf(fg, 2.2f);
                float lb = powf(fb, 2.2f);

                // 2. Apply print crosstalk matrix
                float mr = M[0][0] * lr + M[0][1] * lg + M[0][2] * lb;
                float mg = M[1][0] * lr + M[1][1] * lg + M[1][2] * lb;
                float mb = M[2][0] * lr + M[2][1] * lg + M[2][2] * lb;

                mr = mr < 0.0f ? 0.0f : mr;
                mg = mg < 0.0f ? 0.0f : mg;
                mb = mb < 0.0f ? 0.0f : mb;

                // 3. Highlight desaturation & split-toning (warm highlights, cool teal shadows)
                float luma = 0.2126f * mr + 0.7152f * mg + 0.0722f * mb;
                float sat = 1.08f - 0.30f * clampf_01((luma - 0.55f) / 0.45f);
                mr = luma + (mr - luma) * sat;
                mg = luma + (mg - luma) * sat;
                mb = luma + (mb - luma) * sat;

                // Subtle shadow teal / highlight gold shift
                float shadow_w = (1.0f - clampf_01(luma * 2.5f));
                float high_w = clampf_01((luma - 0.5f) * 2.0f);
                mr += 0.012f * high_w - 0.008f * shadow_w;
                mg += 0.004f * high_w + 0.004f * shadow_w;
                mb -= 0.014f * high_w - 0.015f * shadow_w;

                // 4. Re-encode with filmic S-curve toe/shoulder
                float er = powf(clampf_01(mr), 1.0f / 2.2f);
                float eg = powf(clampf_01(mg), 1.0f / 2.2f);
                float eb = powf(clampf_01(mb), 1.0f / 2.2f);

                er = film_s_curve(er, 1.24f, 0.45f);
                eg = film_s_curve(eg, 1.22f, 0.46f);
                eb = film_s_curve(eb, 1.20f, 0.47f);

                int idx = r + g * LUT_STRIDE_G + b * LUT_STRIDE_B;
                lut.table[idx] = Color4{clampf_01(er), clampf_01(eg), clampf_01(eb), 1.0f};
            }
        }
    }
}

void generate_test_frame(Color4 *frame) {
    uint64_t rng = 0x3D107FE12026ULL;
    for (int y = 0; y < FRAME_H; ++y) {
        float fy = static_cast<float>(y) / static_cast<float>(FRAME_H - 1);
        for (int x = 0; x < FRAME_W; ++x) {
            float fx = static_cast<float>(x) / static_cast<float>(FRAME_W - 1);
            int idx = y * FRAME_W + x;

            float r, g, b;
            if (y < 24) {
                // Smooth neutral gray step/continuous wedge for banding & neutrality check
                r = g = b = fx;
            } else if (y < 64) {
                // 8x2 Macbeth-inspired chromatic swatch grid
                int cell = (x / 32) + ((y - 24) / 20) * 8;
                uint64_t s = rng ^ (static_cast<uint64_t>(cell) * 0x9e3779b97f4a7c15ULL);
                float cr = static_cast<float>((glorp_splitmix64(&s) & 1023ULL)) / 1023.0f;
                float cg = static_cast<float>((glorp_splitmix64(&s) & 1023ULL)) / 1023.0f;
                float cb = static_cast<float>((glorp_splitmix64(&s) & 1023ULL)) / 1023.0f;
                float local_x = static_cast<float>(x % 32) / 31.0f;
                r = clampf_01(cr * (0.4f + 0.6f * local_x));
                g = clampf_01(cg * (0.4f + 0.6f * local_x));
                b = clampf_01(cb * (0.4f + 0.6f * local_x));
            } else {
                // Smooth sunset sky + radial sun glow + skin/foliage tones
                float dx = fx - 0.68f;
                float dy = fy - 0.45f;
                float d2 = dx * dx + dy * dy;
                float sun = expf(-d2 * 18.0f);
                r = clampf_01(0.18f + 0.62f * (1.0f - fy) + 0.35f * fx + 0.85f * sun);
                g = clampf_01(0.24f + 0.42f * sinf(fy * 3.14159f) + 0.65f * sun);
                b = clampf_01(0.65f * (1.0f - 0.7f * fx) * (1.0f - 0.4f * fy) + 0.25f * sun);
            }
            frame[idx] = Color4{r, g, b, 1.0f};
        }
    }
}
