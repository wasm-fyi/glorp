#include "gaborish.hpp"

namespace jxl {

namespace {

// Standard JPEG XL Gaborish 3x3 symmetric weights (center=1, side=w1, corner=w2)
// normalized by (1 + 4*w1 + 4*w2).
constexpr float kGaborW1[3] = { 0.115169525f, 0.115169525f, 0.115169525f };
constexpr float kGaborW2[3] = { 0.061248592f, 0.061248592f, 0.061248592f };

// Approximate inverse Gaborish sharpening weights (derived from deconvolution of kGabor)
constexpr float kInvGaborW1[3] = { -0.0942f, -0.0942f, -0.0942f };
constexpr float kInvGaborW2[3] = { -0.0314f, -0.0314f, -0.0314f };

void convolve_symmetric_3x3(const Plane<float>& in, Plane<float>& out, float w1, float w2) {
    const int w = in.width;
    const int h = in.height;
    const float inv_sum = 1.0f / (1.0f + 4.0f * w1 + 4.0f * w2);
    const float c0 = inv_sum;
    const float c1 = w1 * inv_sum;
    const float c2 = w2 * inv_sum;

    const v128_t vc0 = wasm_f32x4_splat(c0);
    const v128_t vc1 = wasm_f32x4_splat(c1);
    const v128_t vc2 = wasm_f32x4_splat(c2);

    for (int y = 0; y < h; ++y) {
        const int ym = y > 0 ? y - 1 : 0;
        const int yp = y + 1 < h ? y + 1 : h - 1;
        const float* rm = in.row(ym);
        const float* r0 = in.row(y);
        const float* rp = in.row(yp);
        float* dst = out.row(y);

        // Left border pixel
        {
            float side = rm[0] + rp[0] + r0[0] + r0[1];
            float corn = rm[0] + rm[1] + rp[0] + rp[1];
            dst[0] = r0[0] * c0 + side * c1 + corn * c2;
        }

        // Vectorized interior using Relaxed SIMD FMA
        int x = 1;
        for (; x + 4 <= w - 1; x += 4) {
            v128_t center = wasm_v128_load(r0 + x);
            v128_t l0 = wasm_v128_load(r0 + x - 1);
            v128_t r_ = wasm_v128_load(r0 + x + 1);
            v128_t tm = wasm_v128_load(rm + x);
            v128_t bp = wasm_v128_load(rp + x);

            v128_t sides = wasm_f32x4_add(wasm_f32x4_add(l0, r_), wasm_f32x4_add(tm, bp));

            v128_t tl = wasm_v128_load(rm + x - 1);
            v128_t tr = wasm_v128_load(rm + x + 1);
            v128_t bl = wasm_v128_load(rp + x - 1);
            v128_t br = wasm_v128_load(rp + x + 1);
            v128_t corners = wasm_f32x4_add(wasm_f32x4_add(tl, tr), wasm_f32x4_add(bl, br));

            v128_t acc = wasm_f32x4_mul(center, vc0);
            acc = wasm_f32x4_relaxed_madd(sides, vc1, acc);
            acc = wasm_f32x4_relaxed_madd(corners, vc2, acc);
            wasm_v128_store(dst + x, acc);
        }

        // Remainder + right border
        for (; x < w; ++x) {
            const int xm = x > 0 ? x - 1 : 0;
            const int xp = x + 1 < w ? x + 1 : w - 1;
            float side = rm[x] + rp[x] + r0[xm] + r0[xp];
            float corn = rm[xm] + rm[xp] + rp[xm] + rp[xp];
            dst[x] = r0[x] * c0 + side * c1 + corn * c2;
        }
    }
}

} // namespace

void gaborish_inverse(const Image3F& src, Image3F& dst) {
    for (int c = 0; c < 3; ++c) {
        convolve_symmetric_3x3(src.c[c], dst.c[c], kInvGaborW1[c], kInvGaborW2[c]);
    }
}

void gaborish_forward(const Image3F& src, Image3F& dst) {
    for (int c = 0; c < 3; ++c) {
        convolve_symmetric_3x3(src.c[c], dst.c[c], kGaborW1[c], kGaborW2[c]);
    }
}

void apply_epf_filter(const Image3F& src, const Plane<float>& quant_field, float distance, Image3F& dst) {
    // JXL EPF cross-shaped 5-tap edge-preserving filter (channels weighted X:40, Y:5, B:3.5)
    const int w = src.width;
    const int h = src.height;
    constexpr float kChScale[3] = { 40.0f, 5.0f, 3.5f };
    constexpr int kDx[4] = { -1, 1, 0, 0 };
    constexpr int kDy[4] = { 0, 0, -1, 1 };
    const float base_sigma = 0.015f * distance;

    for (int y = 0; y < h; ++y) {
        const int by = y >> 3;
        for (int x = 0; x < w; ++x) {
            const int bx = x >> 3;
            const float qf = quant_field.at(bx, by);
            // Stronger deblocking near 8x8 block boundaries
            const bool on_edge = ((x & 7) == 0 || (x & 7) == 7 || (y & 7) == 0 || (y & 7) == 7);
            const float inv_sigma = 1.0f / (base_sigma * (on_edge ? 1.55f : 0.85f) / (qf + 0.15f));

            const float cx = src.c[0].at(x, y);
            const float cy = src.c[1].at(x, y);
            const float cb = src.c[2].at(x, y);

            float sum_w = 1.0f;
            float acc_x = cx;
            float acc_y = cy;
            float acc_b = cb;

            for (int k = 0; k < 4; ++k) {
                int nx = clampi(x + kDx[k], 0, w - 1);
                int ny = clampi(y + kDy[k], 0, h - 1);
                float nx_v = src.c[0].at(nx, ny);
                float ny_v = src.c[1].at(nx, ny);
                float nb_v = src.c[2].at(nx, ny);

                float sad = fabsf(nx_v - cx) * kChScale[0] +
                            fabsf(ny_v - cy) * kChScale[1] +
                            fabsf(nb_v - cb) * kChScale[2];

                // Fast rational edge weight approximation: max(0, 1 - sad * inv_sigma)^2
                float t = 1.0f - sad * inv_sigma * 0.08f;
                if (t > 0.0f) {
                    float weight = t * t * 0.45f;
                    sum_w += weight;
                    acc_x += weight * nx_v;
                    acc_y += weight * ny_v;
                    acc_b += weight * nb_v;
                }
            }

            float inv_w = 1.0f / sum_w;
            dst.c[0].at(x, y) = acc_x * inv_w;
            dst.c[1].at(x, y) = acc_y * inv_w;
            dst.c[2].at(x, y) = acc_b * inv_w;
        }
    }
}

} // namespace jxl
