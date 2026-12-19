#include "xyb_color.hpp"

namespace jxl {

namespace {

// Exact JPEG XL Opsin absorbance matrix (from ISO/IEC 18181-1)
constexpr float kM00 = 0.30f;
constexpr float kM01 = 0.622f;
constexpr float kM02 = 0.078f;
constexpr float kM10 = 0.23f;
constexpr float kM11 = 0.692f;
constexpr float kM12 = 0.078f;
constexpr float kM20 = 0.24342268924547819f;
constexpr float kM21 = 0.20476744424496821f;
constexpr float kM22 = 0.55180986650955360f;

constexpr float kOpsinBias0 = 0.0037930732552754493f;
constexpr float kOpsinBias1 = 0.0037930732552754493f;
constexpr float kOpsinBias2 = 0.0037930732552754493f;

// Precomputed inverse opsin absorbance matrix (exact inverse of kM)
constexpr float kInv00 =  11.031566901960783f;
constexpr float kInv01 = -9.866943921568629f;
constexpr float kInv02 = -0.16462299647058826f;
constexpr float kInv10 = -3.254147380392157f;
constexpr float kInv11 =  4.418770392156863f;
constexpr float kInv12 = -0.16462299647058826f;
constexpr float kInv20 = -3.6588512862745097f;
constexpr float kInv21 =  2.7129230470588235f;
constexpr float kInv22 =  1.9459282392156863f;

static inline float srgb_u8_to_linear(uint8_t v) {
    float s = static_cast<float>(v) * (1.0f / 255.0f);
    if (s <= 0.04045f) return s * (1.0f / 12.92f);
    return powf((s + 0.055f) * (1.0f / 1.055f), 2.4f);
}

static inline uint8_t linear_to_srgb_u8(float lin) {
    float c = clampf(lin, 0.0f, 1.0f);
    float s;
    if (c <= 0.0031308f) {
        s = c * 12.92f;
    } else {
        s = 1.055f * powf(c, 1.0f / 2.4f) - 0.055f;
    }
    int q = static_cast<int>(s * 255.0f + 0.5f);
    return static_cast<uint8_t>(clampi(q, 0, 255));
}

} // namespace

void srgb_to_xyb(const uint8_t* rgb_in, Image3F& xyb_out) {
    // Build exact 256-entry sRGB->linear LUT
    float lut[256];
    for (int i = 0; i < 256; ++i) {
        lut[i] = srgb_u8_to_linear(static_cast<uint8_t>(i));
    }

    const float neg_cbrt_bias0 = -fast_cbrtf(kOpsinBias0);
    const float neg_cbrt_bias1 = -fast_cbrtf(kOpsinBias1);
    const float neg_cbrt_bias2 = -fast_cbrtf(kOpsinBias2);

    const v128_t vm00 = wasm_f32x4_splat(kM00);
    const v128_t vm01 = wasm_f32x4_splat(kM01);
    const v128_t vm02 = wasm_f32x4_splat(kM02);
    const v128_t vm10 = wasm_f32x4_splat(kM10);
    const v128_t vm11 = wasm_f32x4_splat(kM11);
    const v128_t vm12 = wasm_f32x4_splat(kM12);
    const v128_t vm20 = wasm_f32x4_splat(kM20);
    const v128_t vm21 = wasm_f32x4_splat(kM21);
    const v128_t vm22 = wasm_f32x4_splat(kM22);
    const v128_t vbias = wasm_f32x4_splat(kOpsinBias0);
    const v128_t vhalf = wasm_f32x4_splat(0.5f);
    const v128_t vnb0 = wasm_f32x4_splat(neg_cbrt_bias0);
    const v128_t vnb1 = wasm_f32x4_splat(neg_cbrt_bias1);
    const v128_t vnb2 = wasm_f32x4_splat(neg_cbrt_bias2);

    const int w = xyb_out.width;
    const int h = xyb_out.height;

    for (int y = 0; y < h; ++y) {
        float* px = xyb_out.c[0].row(y);
        float* py = xyb_out.c[1].row(y);
        float* pb = xyb_out.c[2].row(y);
        const uint8_t* src = rgb_in + static_cast<size_t>(y) * static_cast<size_t>(w) * 3;

        for (int x = 0; x < w; x += 4) {
            v128_t vr = wasm_f32x4_make(
                lut[src[(x + 0) * 3 + 0]], lut[src[(x + 1) * 3 + 0]],
                lut[src[(x + 2) * 3 + 0]], lut[src[(x + 3) * 3 + 0]]);
            v128_t vg = wasm_f32x4_make(
                lut[src[(x + 0) * 3 + 1]], lut[src[(x + 1) * 3 + 1]],
                lut[src[(x + 2) * 3 + 1]], lut[src[(x + 3) * 3 + 1]]);
            v128_t vb = wasm_f32x4_make(
                lut[src[(x + 0) * 3 + 2]], lut[src[(x + 1) * 3 + 2]],
                lut[src[(x + 2) * 3 + 2]], lut[src[(x + 3) * 3 + 2]]);

            // Opsin mixed absorbance via Wasm 3.0 Relaxed SIMD FMA
            v128_t m0 = wasm_f32x4_relaxed_madd(vr, vm00, vbias);
            m0 = wasm_f32x4_relaxed_madd(vg, vm01, m0);
            m0 = wasm_f32x4_relaxed_madd(vb, vm02, m0);

            v128_t m1 = wasm_f32x4_relaxed_madd(vr, vm10, vbias);
            m1 = wasm_f32x4_relaxed_madd(vg, vm11, m1);
            m1 = wasm_f32x4_relaxed_madd(vb, vm12, m1);

            v128_t m2 = wasm_f32x4_relaxed_madd(vr, vm20, vbias);
            m2 = wasm_f32x4_relaxed_madd(vg, vm21, m2);
            m2 = wasm_f32x4_relaxed_madd(vb, vm22, m2);

            float tmp0[4], tmp1[4], tmp2[4];
            wasm_v128_store(tmp0, m0);
            wasm_v128_store(tmp1, m1);
            wasm_v128_store(tmp2, m2);

            for (int k = 0; k < 4; ++k) {
                tmp0[k] = fast_cbrtf(tmp0[k]);
                tmp1[k] = fast_cbrtf(tmp1[k]);
                tmp2[k] = fast_cbrtf(tmp2[k]);
            }

            v128_t g0 = wasm_f32x4_add(wasm_v128_load(tmp0), vnb0);
            v128_t g1 = wasm_f32x4_add(wasm_v128_load(tmp1), vnb1);
            v128_t g2 = wasm_f32x4_add(wasm_v128_load(tmp2), vnb2);

            // X = 0.5 * (L - M), Y = 0.5 * (L + M), B = S
            v128_t vx = wasm_f32x4_mul(wasm_f32x4_sub(g0, g1), vhalf);
            v128_t vy = wasm_f32x4_mul(wasm_f32x4_add(g0, g1), vhalf);
            v128_t vbo = g2;

            wasm_v128_store(px + x, vx);
            wasm_v128_store(py + x, vy);
            wasm_v128_store(pb + x, vbo);
        }
    }
}

void xyb_to_srgb(const Image3F& xyb_in, uint8_t* rgb_out) {
    const float cbrt_bias0 = fast_cbrtf(kOpsinBias0);
    const float cbrt_bias1 = fast_cbrtf(kOpsinBias1);
    const float cbrt_bias2 = fast_cbrtf(kOpsinBias2);

    const v128_t vcb0 = wasm_f32x4_splat(cbrt_bias0);
    const v128_t vcb1 = wasm_f32x4_splat(cbrt_bias1);
    const v128_t vcb2 = wasm_f32x4_splat(cbrt_bias2);
    const v128_t vnb = wasm_f32x4_splat(-kOpsinBias0);

    const v128_t vi00 = wasm_f32x4_splat(kInv00);
    const v128_t vi01 = wasm_f32x4_splat(kInv01);
    const v128_t vi02 = wasm_f32x4_splat(kInv02);
    const v128_t vi10 = wasm_f32x4_splat(kInv10);
    const v128_t vi11 = wasm_f32x4_splat(kInv11);
    const v128_t vi12 = wasm_f32x4_splat(kInv12);
    const v128_t vi20 = wasm_f32x4_splat(kInv20);
    const v128_t vi21 = wasm_f32x4_splat(kInv21);
    const v128_t vi22 = wasm_f32x4_splat(kInv22);
    const v128_t vzero = wasm_f32x4_splat(0.0f);
    const v128_t vone = wasm_f32x4_splat(1.0f);

    const int w = xyb_in.width;
    const int h = xyb_in.height;

    for (int y = 0; y < h; ++y) {
        const float* px = xyb_in.c[0].row(y);
        const float* py = xyb_in.c[1].row(y);
        const float* pb = xyb_in.c[2].row(y);
        uint8_t* dst = rgb_out + static_cast<size_t>(y) * static_cast<size_t>(w) * 3;

        for (int x = 0; x < w; x += 4) {
            v128_t vx = wasm_v128_load(px + x);
            v128_t vy = wasm_v128_load(py + x);
            v128_t vb = wasm_v128_load(pb + x);

            v128_t g0 = wasm_f32x4_add(wasm_f32x4_add(vy, vx), vcb0);
            v128_t g1 = wasm_f32x4_add(wasm_f32x4_sub(vy, vx), vcb1);
            v128_t g2 = wasm_f32x4_add(vb, vcb2);

            // Cube and subtract bias
            v128_t l0 = wasm_f32x4_relaxed_madd(wasm_f32x4_mul(g0, g0), g0, vnb);
            v128_t l1 = wasm_f32x4_relaxed_madd(wasm_f32x4_mul(g1, g1), g1, vnb);
            v128_t l2 = wasm_f32x4_relaxed_madd(wasm_f32x4_mul(g2, g2), g2, vnb);

            v128_t r = wasm_f32x4_mul(l0, vi00);
            r = wasm_f32x4_relaxed_madd(l1, vi01, r);
            r = wasm_f32x4_relaxed_madd(l2, vi02, r);
            r = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(r, vzero), vone);

            v128_t g = wasm_f32x4_mul(l0, vi10);
            g = wasm_f32x4_relaxed_madd(l1, vi11, g);
            g = wasm_f32x4_relaxed_madd(l2, vi12, g);
            g = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(g, vzero), vone);

            v128_t b = wasm_f32x4_mul(l0, vi20);
            b = wasm_f32x4_relaxed_madd(l1, vi21, b);
            b = wasm_f32x4_relaxed_madd(l2, vi22, b);
            b = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(b, vzero), vone);

            float rr[4], gg[4], bb[4];
            wasm_v128_store(rr, r);
            wasm_v128_store(gg, g);
            wasm_v128_store(bb, b);

            for (int k = 0; k < 4; ++k) {
                dst[(x + k) * 3 + 0] = linear_to_srgb_u8(rr[k]);
                dst[(x + k) * 3 + 1] = linear_to_srgb_u8(gg[k]);
                dst[(x + k) * 3 + 2] = linear_to_srgb_u8(bb[k]);
            }
        }
    }
}

} // namespace jxl
